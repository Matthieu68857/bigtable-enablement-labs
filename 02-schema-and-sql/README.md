# Lab 2 — Modélisation, ingestion et GoogleSQL (45 min : 30 min + 15 min)

Ce lab est découpé en **deux parties** autour du retour d'expérience (REX) :
- **Partie 1 (30 min — avant le REX) :** Étapes 1 à 3 (création de table avec pre-splits, ingestion Python, requêtes Data API vs GoogleSQL).
- **Partie 2 (15 min — après le REX) :** Étapes 4 à 6 (lancement asynchrone de la Continuous Materialized View, mise en place et test de lecture de l'Authorized View, puis requêtage temps réel de la CMV).

## Objectifs

1. Concevoir un schéma Bigtable adapté à un cas d'usage **catalogue produit e-commerce multi-pays**.
2. Charger rapidement un jeu de données réaliste par lots avec le SDK Python.
3. Comparer les accès **Data API** (`cbt`) et **GoogleSQL** dans Bigtable Studio.
4. Créer une **Continuous Materialized View (CMV)** pour des agrégations temps réel.
5. Isoler l'accès multi-tenant à l'aide d'une **Authorized View** et vérifier l'isolation en lecture.

> **Prérequis :** Environnement virtuel Python activé (`source .venv/bin/activate`) et `scripts/env.sh` sourcé.
>
> **Instance partagée :** Toutes vos ressources (`${CATALOG_TABLE}`, `${CMV_ID}`, `${AUTH_VIEW_ID}`) sont préfixées par `${PARTICIPANT_ID}`. Veillez à bien sélectionner votre propre table dans Bigtable Studio.

---

## Partie 1 — Modélisation, ingestion et GoogleSQL (30 min — avant le REX)

### Étape 1 — Créer la table Catalogue avec des splits initiaux (8 min)

Nous modélisons un catalogue produit servi sur plusieurs pays avec la clé composite suivante :

```text
<COUNTRY>#<SPORT>#<MODEL_ID>
Exemple : FR#running#MOD-00000
```

**Pourquoi cette clé ?**
- Elle supporte nativement les **point reads** (fiche produit exacte) et les **prefix scans** efficaces (`FR#`, `FR#running#`).
- Elle évite les préfixes strictement séquentiels (pas de timestamp en tête).

Créez la table avec 3 column families (`info`, `pricing`, `stock`) et **5 pre-splits** (`ES#,FR#,IT#,PL#,UK#`) qui découpent d'emblée l'espace de clés en **6 tablets équilibrés** (`<ES#` pour `DE#`, puis `ES#`, `FR#`, `IT#`, `PL#`, `UK#`, sans tablet vide en tête) :

```bash
cbt createtable "${CATALOG_TABLE}" \
  "families=info:maxversions=1,pricing:maxversions=5 && maxage=30d,stock:maxversions=1" \
  "splits=ES#,FR#,IT#,PL#,UK#"
```

Vérifiez la table et ses column families :

```bash
cbt ls "${CATALOG_TABLE}"
```

> **Rappel GC (loi de De Morgan — Module 2) :** Une règle GC Bigtable exprime une condition de **suppression**. Avec l'**intersection** (`&&`), une cellule de `pricing` n'est supprimée que si elle dépasse **à la fois** 5 versions **et** 30 jours — ce qui garantit de **conserver les 5 derniers prix même au-delà de 30 jours** (contrairement à `||`, qui effacerait tout prix inactif depuis plus de 30 jours).

---

### Étape 2 — Charger le dataset Catalogue (10 min)

Lancez le script d'ingestion Python (2 000 produits répartis sur 6 pays et 8 sports) :

```bash
python3 02-schema-and-sql/seed_catalog.py --rows 2000
```

Vérifiez quelques lignes avec `cbt` :

Compter les lignes :

```bash
cbt count "${CATALOG_TABLE}"
```

Lire les 5 premiers produits `running` en France :

```bash
cbt read "${CATALOG_TABLE}" prefix="FR#running#" count=5
```

> **Note réplication multi-cluster :** Si l'instance comporte 2 clusters avec l'app profile `default` (`MULTI_CLUSTER_USE_ANY`), un `cbt count` lancé dans la seconde suivant `seed_catalog.py` peut afficher transitoirement moins de 2 000 lignes le temps que la réplication asynchrone converge (relancez la commande 2–3 secondes plus tard).

---

### Étape 3 — Requêter Bigtable avec GoogleSQL (12 min)

Ouvrez la **Console Google Cloud → Bigtable → votre instance → Bigtable Studio** (onglet **Editor** SQL).

Ouvrez le fichier [queries.sql](queries.sql), remplacez `<CATALOG_TABLE>` par la valeur de `echo "${CATALOG_TABLE}"` et exécutez successivement les 4 requêtes :

1. **Point read SQL** sur une fiche produit précise (`WHERE _key = b'FR#running#MOD-00000'`).
2. **Range scan par préfixe** sur un pays et un sport (`WHERE _key LIKE b'FR#running#%'`).
3. **Filtrage typé** avec `CAST` sur une column family (`MAP<BYTES, BYTES>` → `STRING` → `FLOAT64`).
4. **Agrégation par sport** (nombre de références, prix moyen, stock total).

> **Réflexe DBRE :**
> - Dans GoogleSQL pour Bigtable, chaque column family non typée est exposée comme une map `MAP<BYTES, BYTES>`. Les valeurs doivent être explicitement castées (`CAST(pricing['price_eur'] AS STRING)`).
> - **Garde-fou Bigtable Studio (« Allow table scans ») :** Par défaut, l'éditeur SQL de Bigtable Studio bloque les requêtes sans filtre sur `_key` (full table scan). Les requêtes #1 à #4 poussent toutes un filtre de clé (`_key = ...` ou `_key LIKE b'FR#%'`). Si vous lancez un scan complet sans filtre sur `_key` (ou la requête #5 sur une petite CMV), cochez **Allow table scans** dans la barre d'action — en production, isolez ces charges via **Data Boost** (voir Lab 3).

---

## Partie 2 — Continuous Materialized Views et Authorized Views (15 min — après le REX)

> **Reprise après le REX :** Si votre session Cloud Shell s'est réinitialisée, réactivez simplement votre environnement (vos variables ont été sauvegardées dans `~/.bigtable-lab.env`) :
>
> ```bash
> source scripts/env.sh
> ```
>
> ```bash
> source .venv/bin/activate
> ```

### Étape 4 — Lancer la Continuous Materialized View en asynchrone (3 min)

Pour servir des compteurs temps réel par pays/sport sans scanner la table catalogue à chaque requête, lancez la création de votre **Continuous Materialized View (CMV)** en mode `--async` afin que le backfill initial (2 000 lignes sur tous les clusters) s'exécute **en parallèle** pendant l'étape 5 :

```bash
gcloud bigtable materialized-views create "${CMV_ID}" \
  --instance="${INSTANCE_ID}" \
  --deletion-protection=false \
  --async \
  --query="SELECT
    SPLIT(CAST(_key AS STRING), '#')[SAFE_OFFSET(0)] AS country,
    SPLIT(CAST(_key AS STRING), '#')[SAFE_OFFSET(1)] AS sport,
    COUNT(1) AS product_count,
    SUM(SAFE_CAST(CAST(stock['qty_warehouse'] AS STRING) AS INT64)) AS total_warehouse_stock
  FROM \`${CATALOG_TABLE}\`
  GROUP BY country, sport"
```

> **Bonne pratique SQL CMV :** `SAFE_OFFSET` et `SAFE_CAST` protègent la vue matérialisée contre toute ligne malformée (clé sans `#` ou valeur non numérique), évitant les erreurs de mise à jour incrémentale.

---

### Étape 5 — Multi-tenancy avec une Authorized View (6 min)

Imaginons une équipe métier France qui ne doit accéder qu'aux **fiches (`info`) et prix (`pricing`) des produits français (`FR#`)**, sans voir les **stocks (`stock`)** ni les autres pays.

Inspectez le fichier [authorized_view_fr.json](authorized_view_fr.json) (qui filtre sur le préfixe `FR#` et les column families `info` + `pricing` — `gcloud` se charge automatiquement de l'encodage Base64 sans le flag `--pre-encoded`), puis créez l'Authorized View :

```bash
gcloud bigtable authorized-views create "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}" \
  --definition-file=02-schema-and-sql/authorized_view_fr.json
```

Vérifiez la vue, sa politique IAM dédiée, et **testez concrètement l'isolation en lecture via `cbt`** :

1. Inspectez la définition de la vue :

```bash
gcloud bigtable authorized-views describe "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}"
```

2. Vérifiez la politique IAM dédiée à la vue :

```bash
gcloud bigtable authorized-views get-iam-policy "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}"
```

3. Lisez 5 lignes à travers l'Authorized View (uniquement des clés `FR#` et les CF `info` + `pricing`, aucune CF `stock` !) :

```bash
cbt read "${CATALOG_TABLE}" authorized-view="${AUTH_VIEW_ID}" count=5
```

4. Tentez de lire un autre pays (`ES#`) à travers la vue (`0` ligne retournée !) :

```bash
cbt read "${CATALOG_TABLE}" authorized-view="${AUTH_VIEW_ID}" prefix="ES#"
```

> **Réflexe DBRE :** Les Authorized Views évitent la prolifération de tables ou d'instances pour isoler des consommateurs partageant un même dataset, avec **zéro copie de données**. L'IAM s'applique directement au niveau de la vue (`roles/bigtable.reader` ou `roles/bigtable.user`).

---

### Étape 6 — Interroger la CMV et observer la mise à jour incrémentale (6 min)

Vérifiez que le backfill initial de votre CMV est terminé :

```bash
gcloud bigtable materialized-views list --instance="${INSTANCE_ID}"
```

1. Dans **Bigtable Studio → Editor**, exécutez la **requête #5** de [queries.sql](queries.sql) (remplacez `<CMV_ID>` par `echo "${CMV_ID}"` ; cochez **Allow table scans** si demandé) et relevez `product_count` et `total_warehouse_stock` pour `FR` / `running`.
   *(Si le backfill est encore en cours sur un cluster, patientez quelques secondes ou ajoutez l'indice `FROM \`<CMV_ID>\` @{allow_incomplete_view=true}`.)*
2. Ajoutez un nouveau produit `running` en France avec un stock entrepôt de `500` via `cbt set` :

```bash
cbt set "${CATALOG_TABLE}" "FR#running#MOD-99999" \
  info:name="StrideX CMV Demo" \
  info:brand="StrideX" \
  info:sport="running" \
  pricing:price_eur="129.99" \
  stock:qty_warehouse="500" \
  stock:qty_stores="10" \
  stock:status="IN_STOCK"
```

3. Relancez la **requête #5** dans Bigtable Studio quelques secondes plus tard : constatez que `product_count` a augmenté de `+1` et `total_warehouse_stock` de `+500` sur `FR / running`, sans jamais rescanner toute la table !
