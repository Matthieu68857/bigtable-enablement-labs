# Lab 3 — Diagnostic de performance et réflexes Day-2 (60 min)

## Objectifs

1. Comparer un trafic sain et deux anti-patterns classiques (**hotspotting** et **full table scans**).
2. Diagnostiquer l'incident en temps réel avec **Cloud Monitoring**, **Access Patterns** et **Key Visualizer**.
3. Isoler une charge analytique lourde sans impacter la production grâce à **Data Boost**.
4. Configurer un basculement contrôlé (failover) via **app profile** et tester une **restauration de backup**.

> **Prérequis :** Lab 2 terminé (`${CATALOG_TABLE}` peuplée), environnement virtuel Python activé et `scripts/env.sh` sourcé.

---

## Étape 1 — Préparer une table vulnérable au hotspotting (5 min)

Créez une table `orders` volontairement **sans pre-splits** et avec une seule column family `order` :

```bash
cbt createtable "${HOTSPOT_TABLE}" "families=order:maxversions=1"
```

---

## Étape 2 — Baseline saine vs Anti-patterns (20 min)

### 2.1 Trafic nominal (healthy)

Lancez 60 secondes de lectures ciblées (point reads + prefix scans bien distribués) sur `${CATALOG_TABLE}` et notez les latences p50 / p95 / p99 :

```bash
python3 03-ops-and-troubleshooting/load_generator.py \
  --mode healthy \
  --table "${CATALOG_TABLE}" \
  --duration 60 \
  --threads 8
```

### 2.2 Anti-pattern #1 : Hotspotting en écriture

Lancez 90 secondes d'écritures séquentielles (row key commençant par un timestamp croissant `YYYYMMDDHHMMSS#<seq>`). Toutes les écritures frappent le **même tablet** :

```bash
python3 03-ops-and-troubleshooting/load_generator.py \
  --mode hotspot \
  --table "${HOTSPOT_TABLE}" \
  --duration 90 \
  --threads 16
```

### 2.3 Anti-pattern #2 : Full table scans avec filtre sur valeur

Lancez 60 secondes de scans complets filtrant sur une valeur de cellule (sans filtre sur la row key) :

```bash
python3 03-ops-and-troubleshooting/load_generator.py \
  --mode full-scan \
  --table "${CATALOG_TABLE}" \
  --duration 60 \
  --threads 4
```

---

## Étape 3 — Diagnostic dans la Console GCP (15 min)

Ouvrez la **Console GCP → Bigtable → votre instance** et inspectez successivement :

1. **Monitoring :**
   - Comparez **CPU utilization (average)** vs **CPU utilization of hottest node** (l'écart révèle un hotspot !).
   - Observez les pics de **Server latency (p99)** et le ratio **Rows read vs Rows returned**.
2. **Access Patterns (niveau instance / cluster) :**
   - Identifiez la répartition des requêtes par type (`ReadRows` point read vs range scan vs full scan).
   - Repérez les scans inefficaces générés à l'étape 2.3 et leur corrélation avec la latence.
3. **Key Visualizer (sur `${HOTSPOT_TABLE}` puis `${CATALOG_TABLE}`) :**
   - Notez la bande lumineuse concentrée sur l'extrémité droite de l'espace de clés pour `${HOTSPOT_TABLE}` (signature classique d'une clé monotonically increasing).
   - Comparez avec la répartition homogène sur `${CATALOG_TABLE}`.

> **Discussion DBRE :** Quelles alertes Cloud Monitoring mettre en place en priorité ? (ex. `cpu_load_hottest_node > 0.75`, `server_latencies p99`, `storage_utilization`, lag de réplication multi-cluster).

---

## Étape 4 — Isolation analytique avec Data Boost (10 min)

> *Nécessite une instance en édition **Enterprise Plus**.*

Créez un app profile **Data Boost** (compute serverless isolé) afin d'exécuter des scans analytiques sans consommer le CPU des nœuds servant la production :

```bash
gcloud bigtable app-profiles create "${DATABOOST_PROFILE}" \
  --instance="${INSTANCE_ID}" \
  --route-to="${CLUSTER_ID}" \
  --data-boost \
  --data-boost-compute-billing-owner=HOST_PAYS
```

Relancez le scan complet en passant par l'app profile Data Boost :

```bash
python3 03-ops-and-troubleshooting/load_generator.py \
  --mode full-scan \
  --table "${CATALOG_TABLE}" \
  --app-profile "${DATABOOST_PROFILE}" \
  --duration 45 \
  --threads 4
```

Vérifiez dans **Cloud Monitoring** que le CPU des nœuds du cluster reste plat pendant le scan Data Boost.

---

## Étape 5 — Failover via App Profile et Backup / Restore (10 min)

### 5.1 Routage contrôlé (single-cluster vs multi-cluster)

Créez un app profile dédié et observez comment basculer le trafic d'un cluster à l'autre sans redéployer l'application :

```bash
# Création avec routage multi-cluster automatique (HA)
gcloud bigtable app-profiles create "${FAILOVER_PROFILE}" \
  --instance="${INSTANCE_ID}" \
  --route-any \
  --description="Lab 3 HA routing profile"

# Bascule vers un cluster précis (ex. maintenance ou isolation)
gcloud bigtable app-profiles update "${FAILOVER_PROFILE}" \
  --instance="${INSTANCE_ID}" \
  --route-to="${CLUSTER_ID}" \
  --force
```

### 5.2 Backup et restauration dans une nouvelle table

Créez un backup de `${CATALOG_TABLE}` puis restaurez-le dans `${CATALOG_TABLE}-restored` :

```bash
gcloud bigtable backups create "${LAB3_BACKUP_ID}" \
  --instance="${INSTANCE_ID}" \
  --cluster="${CLUSTER_ID}" \
  --table="${CATALOG_TABLE}" \
  --retention-period=1d

gcloud bigtable instances tables restore \
  --source="${LAB3_BACKUP_ID}" \
  --source-instance="${INSTANCE_ID}" \
  --source-cluster="${CLUSTER_ID}" \
  --destination="${CATALOG_TABLE}-restored" \
  --destination-instance="${INSTANCE_ID}"

cbt count "${CATALOG_TABLE}-restored"
```

---

## Fin du lab — Nettoyage

Pensez à lancer le script de nettoyage pour supprimer vos tables, vues, app profiles et backups :

```bash
bash scripts/cleanup.sh
```
