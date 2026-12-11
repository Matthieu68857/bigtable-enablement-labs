# Lab 1 — Prise en main de Bigtable (40 min)

## Objectifs

1. Explorer une instance Bigtable existante (clusters, autoscaling, app profiles).
2. Créer une table, des column families et des politiques de garbage collection (GC) avec `cbt`.
3. Observer le modèle de données Bigtable (clés triées, timestamps, versions multiples).
4. Inspecter la sécurité IAM (instance vs table) et déclencher un premier backup.

> **Prérequis :** Assurez-vous d'avoir sourcé `scripts/env.sh` depuis la racine du dépôt (`PROJECT_ID`, `INSTANCE_ID`, `CLUSTER_ID`, `PARTICIPANT_ID`).

---

## Étape 1 — Explorer l'instance et ses clusters (10 min)

Listez les détails de votre instance, de ses clusters et de ses app profiles :

```bash
gcloud bigtable instances describe "${INSTANCE_ID}"

gcloud bigtable clusters list --instances="${INSTANCE_ID}"

gcloud bigtable app-profiles list --instance="${INSTANCE_ID}"
```

**Points à observer (en CLI et dans la Console GCP → Bigtable) :**
- Quelle est l'édition de l'instance (Standard, Enterprise, Enterprise Plus) ?
- L'autoscaling est-il activé sur chaque cluster ? Quels sont les seuils min/max de nœuds et la cible CPU ?
- Combien de clusters existent et dans quelles zones/régions ?
- Comment est configuré l'app profile `default` (routage mono-cluster ou multi-cluster) ?

---

## Étape 2 — Créer une table et des column families avec `cbt` (10 min)

Créez votre table sandbox avec deux column families :
- `meta` : informations stables (on ne garde qu'une seule version par cellule).
- `events` : historique récent (on garde les 3 dernières versions OU les cellules de moins de 7 jours).

```bash
cbt createtable "${LAB1_TABLE}" \
  "families=meta:maxversions=1,events:maxversions=3 || maxage=7d"
```

Vérifiez la structure et les politiques de garbage collection :

```bash
cbt ls "${LAB1_TABLE}"
```

Ajoutez ensuite une troisième column family `metrics` et appliquez-lui une politique de rétention par âge uniquement :

```bash
cbt createfamily "${LAB1_TABLE}" metrics
cbt setgcpolicy "${LAB1_TABLE}" metrics maxage=30d
cbt ls "${LAB1_TABLE}"
```

> **Réflexe DBRE :** Le garbage collection Bigtable est **asynchrone** (exécuté lors des compactions en arrière-plan). Une cellule expirée peut donc rester lisible temporairement tant que la compaction n'a pas eu lieu, sauf si votre requête filtre explicitement sur le timestamp ou `cells-per-column`.

---

## Étape 3 — Écrire, versionner et lire des données (10 min)

Écrivez plusieurs valeurs sur la même clé afin d'observer le versionnement par timestamp :

```bash
cbt set "${LAB1_TABLE}" "store#fr-lille#001" \
  meta:city="Lille" \
  meta:status="OPEN"

cbt set "${LAB1_TABLE}" "store#fr-lille#001" \
  events:last_check="OK-v1"

sleep 1

cbt set "${LAB1_TABLE}" "store#fr-lille#001" \
  events:last_check="OK-v2"

sleep 1

cbt set "${LAB1_TABLE}" "store#fr-lille#001" \
  events:last_check="OK-v3"
```

Ajoutez une deuxième ligne puis lisez les données :

```bash
cbt set "${LAB1_TABLE}" "store#fr-paris#002" \
  meta:city="Paris" \
  meta:status="OPEN" \
  events:last_check="OK-v1"

# Lecture complète de la table (toutes les versions visibles)
cbt read "${LAB1_TABLE}"

# Lecture limitée à la dernière version par cellule
cbt read "${LAB1_TABLE}" cells-per-column=1

# Lecture par préfixe de row key (très efficace car les clés sont triées lexicographiquement)
cbt read "${LAB1_TABLE}" prefix="store#fr-lille"
```

**Question de réflexion :** Que se passe-t-il si vous écrivez une 4e version sur `meta:status` vs sur `events:last_check` ?

---

## Étape 4 — IAM granulaire et premier backup (10 min)

Inspectez la politique IAM au niveau de l'instance puis au niveau de votre table :

```bash
gcloud bigtable instances get-iam-policy "${INSTANCE_ID}"

gcloud bigtable instances tables get-iam-policy "${LAB1_TABLE}" \
  --instance="${INSTANCE_ID}"
```

Créez un backup à la demande de votre table (rétention 1 jour) :

```bash
gcloud bigtable backups create "${LAB1_BACKUP_ID}" \
  --instance="${INSTANCE_ID}" \
  --cluster="${CLUSTER_ID}" \
  --table="${LAB1_TABLE}" \
  --retention-period=1d
```

Vérifiez le statut et la taille du backup :

```bash
gcloud bigtable backups list \
  --instance="${INSTANCE_ID}" \
  --cluster="${CLUSTER_ID}"
```

> **Réflexe DBRE :** Les backups Bigtable sont stockés au niveau d'un **cluster** (pas de l'instance) et ne consomment quasiment pas de CPU sur le cluster lors de la création. Ils peuvent être restaurés dans une nouvelle table sur le même cluster ou vers un autre cluster/projet.
