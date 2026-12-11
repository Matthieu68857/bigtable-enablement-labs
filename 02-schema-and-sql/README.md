# Lab 2 — Modélisation, ingestion et GoogleSQL (50 min)

## Objectifs

1. Concevoir un schéma Bigtable adapté à un cas d'usage **catalogue produit e-commerce multi-pays**.
2. Charger rapidement un jeu de données réaliste par lots avec le SDK Python.
3. Comparer les accès **Data API** (`cbt`) et **GoogleSQL** dans Bigtable Studio.
4. Créer une **Continuous Materialized View (CMV)** pour des agrégations temps réel.
5. Isoler l'accès multi-tenant à l'aide d'une **Authorized View**.

> **Prérequis :** Environnement virtuel Python activé (`source .venv/bin/activate`) et `scripts/env.sh` sourcé.

---

## Étape 1 — Créer la table Catalogue avec des splits initiaux (10 min)

Nous modélisons un catalogue produit servi sur plusieurs pays avec la clé composite suivante :

```text
<COUNTRY>#<SPORT>#<MODEL_ID>
Exemple : FR#running#MOD-00042
```

**Pourquoi cette clé ?**
- Elle supporte nativement les **point reads** (fiche produit exacte) et les **prefix scans** efficaces (`FR#`, `FR#running#`).
- Elle évite les préfixes strictement séquentiels (pas de timestamp en tête).

Créez la table avec 3 column families (`info`, `pricing`, `stock`) et des **pre-splits** sur les pays afin de répartir la charge dès la première écriture :

```bash
cbt createtable "${CATALOG_TABLE}" \
  "families=info:maxversions=1,pricing:maxversions=5,stock:maxversions=1" \
  "splits=DE#,ES#,FR#,IT#,PL#,UK#"

cbt ls "${CATALOG_TABLE}"
```

> **Note :** `pricing` conserve 5 versions (historique des derniers changements de prix), tandis que `info` et `stock` ne gardent que l'état courant (`maxversions=1`).

---

## Étape 2 — Charger le dataset Catalogue (10 min)

Lancez le script d'ingestion Python (2 000 produits répartis sur 6 pays et 8 sports) :

```bash
python3 02-schema-and-sql/seed_catalog.py --rows 2000
```

Vérifiez quelques lignes avec `cbt` :

```bash
# Compter les lignes
cbt count "${CATALOG_TABLE}"

# Lire les 5 premiers produits running en France
cbt read "${CATALOG_TABLE}" prefix="FR#running#" count=5
```

---

## Étape 3 — Requêter Bigtable avec GoogleSQL (10 min)

Ouvrez la **Console Google Cloud → Bigtable → votre instance → Bigtable Studio** (onglet **Query**).

Ouvrez le fichier [queries.sql](queries.sql), remplacez `<CATALOG_TABLE>` par la valeur de `echo "${CATALOG_TABLE}"` et exécutez successivement les 4 requêtes :

1. **Point read SQL** sur une fiche produit précise (`WHERE _key = ...`).
2. **Range scan par préfixe** sur un pays et un sport (`WHERE _key LIKE 'FR#running#%'`).
3. **Filtrage typé** avec `CAST` sur une column family (`MAP<BYTES, BYTES>` → `STRING` → `FLOAT64`).
4. **Agrégation par sport** (nombre de références, prix moyen, stock total).

> **Réflexe DBRE :** Dans GoogleSQL pour Bigtable, chaque column family est exposée comme une map `MAP<BYTES, BYTES>`. Les colonnes doivent être explicitement castées (`CAST(pricing['price_eur'] AS STRING)`). Attention aux requêtes analytiques sans filtre sur `_key` : elles déclenchent un scan complet (à isoler via **Data Boost** en production — voir Lab 3).

---

## Étape 4 — Créer une Continuous Materialized View (10 min)

Pour servir des compteurs temps réel par pays/sport sans scanner la table catalogue à chaque requête, créez une **Continuous Materialized View (CMV)** :

```bash
gcloud bigtable materialized-views create "${CMV_ID}" \
  --instance="${INSTANCE_ID}" \
  --deletion-protection=false \
  --query="SELECT
    SPLIT(CAST(_key AS STRING), '#')[OFFSET(0)] AS country,
    SPLIT(CAST(_key AS STRING), '#')[OFFSET(1)] AS sport,
    COUNT(1) AS product_count,
    SUM(CAST(CAST(stock['qty_warehouse'] AS STRING) AS INT64)) AS total_warehouse_stock
  FROM \`${CATALOG_TABLE}\`
  GROUP BY country, sport"
```

Vérifiez la création de la vue :

```bash
gcloud bigtable materialized-views list --instance="${INSTANCE_ID}"
```

Dans **Bigtable Studio**, interrogez directement la vue matérialisée (requête #5 de [queries.sql](queries.sql)) et observez la mise à jour incrémentale après ajout d'un nouveau produit via `cbt set`.

---

## Étape 5 — Multi-tenancy avec une Authorized View (10 min)

Imaginons une équipe métier France qui ne doit lire que les **prix (`pricing`) des produits français (`FR#`)**, sans accéder au reste du catalogue ni aux autres pays.

Inspectez le fichier [authorized_view_fr.json](authorized_view_fr.json) (le préfixe `FR#` est encodé en base64 : `RlIj`), puis créez l'Authorized View :

```bash
gcloud bigtable authorized-views create "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}" \
  --definition-file=02-schema-and-sql/authorized_view_fr.json
```

Vérifiez la vue et sa politique IAM dédiée :

```bash
gcloud bigtable authorized-views describe "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}"

gcloud bigtable authorized-views get-iam-policy "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}"
```

> **Réflexe DBRE :** Les Authorized Views évitent la prolifération de tables ou d'instances pour isoler des consommateurs partageant un même dataset. L'IAM s'applique directement au niveau de la vue (`roles/bigtable.reader` ou `roles/bigtable.user`).
