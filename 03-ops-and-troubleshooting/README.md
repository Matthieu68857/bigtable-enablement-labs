# Lab 3 — Diagnostic de performance et réflexes Day-2 (55 min)

## Objectifs

1. Comparer un trafic sain et deux anti-patterns classiques (**hotspotting** et **full table scans**).
2. Diagnostiquer l'incident avec **System insights**, **Access Patterns** et les diagnostics instantanés côté serveur (**`cbt include-stats=full`** et **Bigtable Studio Query Plan**) sur une instance partagée.
3. Isoler une charge analytique lourde sans impacter la production grâce à **Data Boost**.
4. Configurer un basculement contrôlé (failover) via **app profile** et pratiquer un **backup / restore** complet.

> **Prérequis :** Lab 2 terminé (`${CATALOG_TABLE}` peuplée), environnement virtuel Python activé (`source .venv/bin/activate`) et `scripts/env.sh` sourcé.
>
> **Instance partagée (~12 participants) :**
> - Vous allez créer et utiliser votre propre **app profile dédié (`${APP_PROFILE}`)** pour toutes les injections de charge : cela vous permet d'isoler votre trafic dans **System insights** (onglet *Application Profiles*) et **Access Patterns** (*Group by: App profile*) sans le mélanger avec celui des autres participants.
> - **Note Key Visualizer :** Key Visualizer requiert **≥ 1 Go de données stockées par cluster**, jusqu'à **1 heure** d'initialisation et des tranches de **15 minutes** — il est donc couvert dans les slides du Module 3 plutôt que sur les petites tables sandbox de ce lab de 55 min.
> - Les paramètres `--threads` et `--duration` ci-dessous sont calibrés pour générer des signaux clairs sans saturer le cluster partagé. **Ne modifiez jamais l'app profile `default`.**

---

## Étape 1 — Préparer la table hotspot et votre App Profile dédié (5 min)

1. Créez une table `orders` volontairement **sans pre-splits** et avec une seule column family `order` :

```bash
cbt createtable "${HOTSPOT_TABLE}" "families=order:maxversions=1"
```

2. Créez votre **app profile dédié** (routage multi-cluster automatique HA + priorité `PRIORITY_HIGH` comme vu au Module 3) qui isolera votre trafic dans System insights et Access Patterns, et servira également au test de failover à l'étape 5 :

```bash
gcloud bigtable app-profiles create "${APP_PROFILE}" \
  --instance="${INSTANCE_ID}" \
  --route-any \
  --priority=PRIORITY_HIGH \
  --description="Lab 3 isolated app profile (${PARTICIPANT_ID})"
```

---

## Étape 2 — Baseline saine vs Anti-patterns (15 min)

Toutes les commandes ci-dessous passent explicitement `--app-profile "${APP_PROFILE}"` (le script refuse de tourner sans app profile dédié pour ne pas polluer `default`). Notez les latences **p50 / p95 / p99** affichées dans le terminal à la fin de chaque tir !

### 2.1 Trafic nominal (healthy)

Lancez 45 secondes de lectures ciblées (75 % point reads avec `CellsColumnLimitFilter(1)` + 25 % petits prefix scans bien distribués) sur `${CATALOG_TABLE}` :

```bash
python3 03-ops-and-troubleshooting/load_generator.py \
  --mode healthy \
  --table "${CATALOG_TABLE}" \
  --app-profile "${APP_PROFILE}" \
  --duration 45 \
  --threads 4
```

### 2.2 Anti-pattern #1 : Hotspotting en écriture

Lancez 60 secondes d'écritures séquentielles (row key commençant par un timestamp croissant `YYYYMMDDHHMMSSffffff#<worker_id>#<seq>`). Toutes les écritures frappent le **même tablet** :

```bash
python3 03-ops-and-troubleshooting/load_generator.py \
  --mode hotspot \
  --table "${HOTSPOT_TABLE}" \
  --app-profile "${APP_PROFILE}" \
  --duration 60 \
  --threads 6
```

### 2.3 Anti-pattern #2 : Full table scans avec filtre sur valeur

Lancez 45 secondes de scans complets filtrant sur une valeur de cellule (`ValueRegexFilter(b".*Ultra.*")`, sans filtre sur la row key) — ~2 000 lignes scannées pour ~250 retournées (ratio 8:1) :

```bash
python3 03-ops-and-troubleshooting/load_generator.py \
  --mode full-scan \
  --table "${CATALOG_TABLE}" \
  --app-profile "${APP_PROFILE}" \
  --duration 45 \
  --threads 2
```

---

## Étape 3 — Diagnostic dans la Console GCP & côté serveur (15 min)

*(Prévoyez 2 à 3 minutes de latence d'agrégation System insights / Access Patterns après la fin des tirs ; commencez par le diagnostic instantané en 3.3 si les graphiques sont encore en train de se rafraîchir !)*

Ouvrez la **Console GCP → Bigtable → `${INSTANCE_ID}`** et inspectez successivement :

### 3.1 System insights (onglets *Application Profiles* et *Instance*)

1. Ouvrez **System insights → onglet `Application Profiles`** :
   - Repérez la courbe correspondant à votre **`${APP_PROFILE}`** sur **CPU utilization**, **Read latency** / **Write latency** (sélectionnez **99th percentile**, métrique `server/latencies`) et **Rows read**.
   - Comparez la latence p99 entre la phase `healthy` et la phase `full-scan`.
2. Basculez sur **System insights → onglet `Instance`** (laissez **Group by : Cluster**, métriques au niveau cluster sans label `app_profile`) :
   - Comparez **CPU utilization** (`cluster/cpu_load`) vs **CPU utilization (hottest node) high granularity** (`cluster/cpu_load_hottest_node_high_granularity`).
   - *(Note : un écart entre la moyenne cluster et le nœud le plus chaud n'est visible que sur un cluster d'**au moins 2 nœuds** ; sur un cluster à 1 nœud, les deux courbes sont identiques.)*

### 3.2 Access Patterns (menu latéral *Access patterns*)

1. Ouvrez **Access patterns** dans le menu de gauche de l'instance.
2. Sélectionnez votre **Cluster**, puis dans **Group by**, choisissez **`App profile`** pour isoler les séries de votre **`${APP_PROFILE}`**.
3. Identifiez les classes de requêtes générées automatiquement par Bigtable :
   - `POINT_READ` et `SHORT_SCAN` (étape 2.1 `healthy`)
   - `POINT_WRITE` (étape 2.2 `hotspot`)
   - `SPARSE_READ` / `BULK_READ` (étape 2.3 `full-scan` avec `ValueRegexFilter`)
4. Comparez les graphiques **Scanned rows** vs **Returned rows** et **Cells seen** vs **Sent cells** : constatez le coût CPU caché des filtres sur valeur sans filtre de row key !

### 3.3 Diagnostic instantané côté serveur (`cbt include-stats=full` + Query Plan)

Pour diagnostiquer une requête en **moins d'une seconde** (sans attendre les métriques agrégées) :

1. **Comparer un prefix scan vs une regex sans préfixe via `cbt include-stats=full` :**

Scan ciblé par préfixe (efficace : `RowsSeen ≈ RowsReturned`) :

```bash
cbt read "${CATALOG_TABLE}" prefix="FR#running#" keys-only=true count=5 include-stats=full
```

Anti-pattern : regex sur la row key sans préfixe (scanne de nombreuses lignes avant d'en retourner 5 !) :

```bash
cbt read "${CATALOG_TABLE}" regex=".*#running#.*" keys-only=true count=5 include-stats=full
```

Observez les compteurs `RowsSeenCount`, `RowsReturnedCount`, `CellsSeenCount` et `FrontendLatency` affichés à la fin de chaque commande.

2. **Inspecter le Query Plan dans Bigtable Studio :**
   - Ouvrez **Bigtable Studio → Editor**, exécutez d'abord une requête avec préfixe (`WHERE _key LIKE b'FR#running#%'`), puis une requête sans filtre de clé (`WHERE CAST(info['name'] AS STRING) LIKE '%Ultra%'`, en cochant **Allow table scans**).
   - Ouvrez l'onglet **Query Plan** dans le panneau de résultats et comparez l'opérateur de scan (key-range pushdown vs full table scan).

> **Discussion DBRE :** Quelles alertes Cloud Monitoring mettre en place en priorité ? (`cluster/cpu_load_hottest_node > 0.75` ou `cpu_load_hottest_node_high_granularity`, `server/latencies` p99, `cluster/storage_utilization`, `replication/max_delay`). Et en cas de soupçon de hotspot en production, utilisez aussi `gcloud bigtable hot-tablets list "${CLUSTER_ID}" --instance="${INSTANCE_ID}"` (granularité 1 minute, 24 h d'historique) !

---

## Étape 4 — Isolation analytique avec Data Boost (10 min)

> *Data Boost sur Data API (SSD) est disponible en Enterprise et Enterprise Plus ; l'exécution de **requêtes GoogleSQL via Data Boost** dans Bigtable Studio nécessite l'édition **Enterprise Plus**.*

Créez un app profile **Data Boost** (compute serverless isolé, lecture seule, routage mono-cluster obligatoire) afin d'exécuter des scans analytiques sans consommer le CPU des nœuds servant la production :

```bash
gcloud bigtable app-profiles create "${DATABOOST_PROFILE}" \
  --instance="${INSTANCE_ID}" \
  --route-to="${CLUSTER_ID}" \
  --data-boost \
  --data-boost-compute-billing-owner=HOST_PAYS
```

Exécutez une requête analytique de **scan complet** (sans filtre sur `_key`) directement depuis **Bigtable Studio** sur votre app profile Data Boost :

1. Ouvrez **Console GCP → Bigtable → `${INSTANCE_ID}` → Bigtable Studio → Editor** *(onglet SQL Editor — le Query Builder ne supporte pas Data Boost)*.
2. À côté du bouton **Run**, dans le sélecteur **App profile**, sélectionnez **`${DATABOOST_PROFILE}`** *(notez que la case **Allow table scans** se coche et se verrouille automatiquement)*.
3. Exécutez la requête suivante 2 à 3 fois (remplacez `<CATALOG_TABLE>` par `echo "${CATALOG_TABLE}"`) :

```sql
SELECT
  SPLIT(CAST(_key AS STRING), '#')[SAFE_OFFSET(0)] AS country,
  CAST(info['sport'] AS STRING) AS sport,
  COUNT(1) AS nb_products,
  ROUND(AVG(SAFE_CAST(CAST(pricing['price_eur'] AS STRING) AS FLOAT64)), 2) AS avg_price_eur,
  SUM(SAFE_CAST(CAST(stock['qty_warehouse'] AS STRING) AS INT64)) AS total_warehouse_stock
FROM `<CATALOG_TABLE>`
WHERE CAST(info['name'] AS STRING) LIKE '%Ultra%'
GROUP BY country, sport
ORDER BY nb_products DESC;
```

4. **Bonus CLI (`cbt` supporte Data Boost via le client Go) :** testez aussi une lecture Data API directement sur Data Boost depuis Cloud Shell :

```bash
cbt read "${CATALOG_TABLE}" app-profile="${DATABOOST_PROFILE}" count=5
```

> **Notes DBRE Data Boost :**
> - Clients officiellement supportés : **Bigtable Studio / GoogleSQL (Enterprise Plus)**, **BigQuery** (tables externes), **Dataflow** (Apache Beam ≥ 2.54.0), **Spark**, **Java** (≥ 2.31.0) et **Go / `cbt`**. Le SDK Python (`google-cloud-bigtable`) ne supporte pas encore Data Boost et renvoie `501 UNIMPLEMENTED: Client does not support Data Boost yet`.
> - Data Boost est **incompatible avec CMEK** (chiffrement géré par le client) et les **endpoints régionaux**.

Vérifiez dans **System insights → onglet `Application Profiles`** (sur la courbe `${DATABOOST_PROFILE}`, après ~2 min) le graphique **Data Boost serverless processing units** (`server/data_boost/spu_usage`), tandis que la consommation CPU sur les nœuds du cluster reste à 0 pour cet app profile.

---

## Étape 5 — Failover via App Profile et Backup / Restore (10 min)

### 5.1 Routage contrôlé (multi-cluster → single-cluster → multi-cluster)

Utilisez votre app profile dédié `${APP_PROFILE}` (créé en mode `--route-any` à l'étape 1) pour basculer votre trafic vers un cluster précis sans redéployer l'application, puis revenir en routage multi-cluster :

1. Basculez vers un cluster précis (ex. maintenance, isolation ou transactions mono-ligne) :

```bash
gcloud bigtable app-profiles update "${APP_PROFILE}" \
  --instance="${INSTANCE_ID}" \
  --route-to="${CLUSTER_ID}" \
  --force
```

2. Vérifiez la configuration de routage :

```bash
gcloud bigtable app-profiles describe "${APP_PROFILE}" \
  --instance="${INSTANCE_ID}"
```

3. Revenez au routage multi-cluster automatique (HA) :

```bash
gcloud bigtable app-profiles update "${APP_PROFILE}" \
  --instance="${INSTANCE_ID}" \
  --route-any \
  --force
```

> **Options avancées App Profiles (Module 3) :**
> - `--restrict-to=cluster-a,cluster-b` avec `--route-any` : **Cluster Groups** (basculement limité à un sous-ensemble de clusters, ex. isoler un cluster batch/analytique).
> - `--transactional-writes` avec `--route-to` : autorise les **transactions mono-ligne** (`CheckAndMutateRow`, `ReadModifyWriteRow`), uniquement en routage mono-cluster.

### 5.2 Backup et restauration dans une nouvelle table

Créez un backup à la demande de `${CATALOG_TABLE}` (rétention 1 jour) puis restaurez-le dans une **nouvelle table** `${CATALOG_TABLE}-restored` :

1. Créez le backup à la demande :

```bash
gcloud bigtable backups create "${LAB3_BACKUP_ID}" \
  --instance="${INSTANCE_ID}" \
  --cluster="${CLUSTER_ID}" \
  --table="${CATALOG_TABLE}" \
  --retention-period=1d
```

2. Vérifiez que le backup apparaît dans la liste :

```bash
gcloud bigtable backups list \
  --instance="${INSTANCE_ID}" \
  --cluster="${CLUSTER_ID}"
```

3. Restaurez le backup dans une nouvelle table `${CATALOG_TABLE}-restored` :

```bash
gcloud bigtable instances tables restore \
  --source="${LAB3_BACKUP_ID}" \
  --source-instance="${INSTANCE_ID}" \
  --source-cluster="${CLUSTER_ID}" \
  --destination="${CATALOG_TABLE}-restored" \
  --destination-instance="${INSTANCE_ID}"
```

4. Vérifiez le nombre de lignes restaurées :

```bash
cbt count "${CATALOG_TABLE}-restored"
```

> **Réflexes DBRE Backup & PRA (Module 3) :**
> - **Standard vs Hot Backups :** Ajoutez `--backup-type=HOT` (sur instances SSD uniquement) pour une restauration sans temps de chauffe post-restore (RTO optimal ; transition automatique vers Standard après la durée configurée, 24 h à 10 j en politique automatisée).
> - **Copie inter-région / inter-projet :** `gcloud bigtable backups copy` permet de répliquer un backup vers un autre cluster/région ou projet pour se protéger d'une perte régionale ou logique.
> - **Piège post-restore :** Une table restaurée **n'hérite ni des politiques de Garbage Collection (GC), ni de la deletion protection, ni de la politique de backups automatisés, ni des Authorized Views** de la table source — pensez à les réappliquer immédiatement après restauration !

---

## Fin du lab — Nettoyage

Pensez à lancer le script de nettoyage pour supprimer proprement toutes vos tables, vues, app profiles et backups :

```bash
bash scripts/cleanup.sh
```
