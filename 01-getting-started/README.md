# Lab 1 — Prise en main de Bigtable (40 min)

## Objectifs

1. Explorer une instance Bigtable dans la **Console GCP** et en CLI (`gcloud`) : édition, clusters, autoscaling, app profiles.
2. Créer une table, ses **column families** et ses politiques de **garbage collection (GC)** en combinant `cbt` et la Console.
3. Comprendre concrètement la **row key** (unique index trié lexicographiquement), le versionnement par timestamp et les différents modes de lecture (point read, prefix scan, range scan).
4. Explorer et modifier des données visuellement dans **Bigtable Studio** puis déclencher un **backup** à la demande.

> **Prérequis :** Assurez-vous d'avoir sourcé `scripts/env.sh` depuis la racine du dépôt (`PROJECT_ID`, `INSTANCE_ID`, `CLUSTER_ID`, `PARTICIPANT_ID`).

---

## Étape 1 — Explorer l'instance : Console GCP & CLI (8 min)

### 1.1 Dans la Console GCP

Ouvrez **Google Cloud Console → Bigtable → Instances → `${INSTANCE_ID}`** et relevez :
- L'**édition** de l'instance (Standard, Enterprise ou Enterprise Plus).
- Le nombre de **clusters**, leurs zones/régions et le mode de scaling (**manuel** vs **autoscaling** : min/max de nœuds, cible CPU et cible stockage).
- Les **App profiles** configurés (routage mono-cluster ou multi-cluster, et éventuel profil Data Boost).

### 1.2 Équivalent en CLI (`gcloud`)

Vérifiez que vous retrouvez les mêmes informations depuis Cloud Shell :

```bash
gcloud bigtable instances describe "${INSTANCE_ID}"

gcloud bigtable clusters list --instances="${INSTANCE_ID}"

gcloud bigtable app-profiles list --instance="${INSTANCE_ID}"
```

---

## Étape 2 — Tables, Column Families & Garbage Collection (10 min)

Dans Bigtable, les colonnes sont regroupées en **column families** définies à l'avance, chacune portant sa propre **politique de garbage collection (GC)** (combien de versions conserver, ou pendant combien de temps).

### 2.1 Créer la table avec `cbt`

Créez votre table sandbox avec deux column families :
- `meta` : attributs stables (on ne garde que la dernière version : `maxversions=1`).
- `events` : historique d'événements (on garde les 3 dernières versions **ou** les cellules de moins de 7 jours).

```bash
cbt createtable "${LAB1_TABLE}" \
  "families=meta:maxversions=1,events:maxversions=3 || maxage=7d"

cbt ls "${LAB1_TABLE}"
```

### 2.2 Exercice Console — Ajouter une Column Family depuis l'UI

1. Dans la Console GCP, ouvrez votre instance puis **Tables → `${LAB1_TABLE}`**.
2. Cliquez sur **Edit table** (ou **Manage column families**).
3. Ajoutez une nouvelle column family nommée `metrics` avec une politique de GC basée sur l'âge uniquement : **30 jours** (`maxage=30d`).
4. Sauvegardez, puis vérifiez depuis Cloud Shell que la modification est immédiatement visible :

```bash
cbt ls "${LAB1_TABLE}"
```

> **Réflexe DBRE :** Le garbage collection Bigtable est **asynchrone** (appliqué lors des compactions en arrière-plan). Une cellule expirée ou dépassant `maxversions` peut rester lisible temporairement tant que la compaction n'a pas eu lieu, sauf si la requête applique un filtre (`cells-per-column=1` ou filtre de timestamp).

---

## Étape 3 — Row Keys, Versionnement & Bigtable Studio (14 min)

### 3.1 Qu'est-ce qu'une Row Key ?

Bigtable ne possède **aucun index secondaire natif** : la **row key** est l'unique clé primaire de la table. Toutes les lignes sont stockées **triées par ordre lexicographique (octets)** sur cette clé.

Concevoir une bonne row key consiste donc à placer en préfixe les dimensions sur lesquelles on veut filtrer en lecture rapide. Ici, nous utilisons un préfixe hiérarchique lisible :

```text
store#<pays>-<ville>#<numero_magasin_dans_la_ville>
Exemples : store#fr-lille#001, store#fr-lille#002, store#fr-paris#001, store#es-madrid#001
```

### 3.2 Insérer des données et observer le versionnement

Insérez 4 magasins (dont deux à Lille et un à Paris, chacun numéroté à partir de `001` dans sa ville) et écrivez plusieurs versions horodatées sur `store#fr-lille#001` :

```bash
# Magasin 001 de Lille + 3 versions successives sur events:last_check
cbt set "${LAB1_TABLE}" "store#fr-lille#001" \
  meta:city="Lille" \
  meta:status="OPEN" \
  metrics:daily_visitors="1250"

cbt set "${LAB1_TABLE}" "store#fr-lille#001" events:last_check="OK-v1"
sleep 1
cbt set "${LAB1_TABLE}" "store#fr-lille#001" events:last_check="OK-v2"
sleep 1
cbt set "${LAB1_TABLE}" "store#fr-lille#001" events:last_check="OK-v3"

# Deuxième magasin à Lille (002), premier à Paris (001) et premier à Madrid (001)
cbt set "${LAB1_TABLE}" "store#fr-lille#002" \
  meta:city="Lille" meta:status="OPEN" events:last_check="OK-v1"

cbt set "${LAB1_TABLE}" "store#fr-paris#001" \
  meta:city="Paris" meta:status="OPEN" events:last_check="OK-v1"

cbt set "${LAB1_TABLE}" "store#es-madrid#001" \
  meta:city="Madrid" meta:status="MAINTENANCE" events:last_check="WARN-v1"
```

### 3.3 Tester les différents modes de lecture

```bash
# 1. Point read exact (le plus rapide)
cbt lookup "${LAB1_TABLE}" "store#fr-lille#001"

# 2. Prefix scan par ville (retourne Lille 001 et Lille 002 uniquement)
cbt read "${LAB1_TABLE}" prefix="store#fr-lille#" cells-per-column=1

# 3. Prefix scan par pays (retourne Lille + Paris, mais pas Madrid)
cbt read "${LAB1_TABLE}" prefix="store#fr-" cells-per-column=1

# 4. Range scan borné (attention : la borne end est exclusive !)
cbt read "${LAB1_TABLE}" start="store#es-madrid#001" end="store#fr-paris#001" cells-per-column=1
```

**Mini-défi versionnement :** Mettez à jour `meta:status="CLOSED"` sur `store#fr-lille#001` puis comparez `cbt lookup "${LAB1_TABLE}" "store#fr-lille#001"` avec et sans `cells-per-column=1`. Pourquoi voit-on potentiellement encore l'ancienne valeur `"OPEN"` juste après l'écriture malgré `maxversions=1` ?

### 3.4 Exercice Console — Explorer et éditer dans Bigtable Studio

1. Dans la Console GCP, allez dans **Bigtable Studio → Explorer** et sélectionnez `${LAB1_TABLE}`.
2. Vérifiez l'ordre d'affichage des clés : `store#es-madrid#001` apparaît **avant** `store#fr-lille#001` (ordre lexicographique).
3. Dépliez `store#fr-lille#001` pour visualiser les timestamps des 3 versions de `events:last_check`.
4. Ajoutez directement depuis l'interface une nouvelle ligne `store#fr-lyon#001` avec `meta:city="Lyon"` et `meta:status="OPEN"`, puis vérifiez-la côté CLI :

```bash
cbt read "${LAB1_TABLE}" prefix="store#fr-" cells-per-column=1
```

---

## Étape 4 — Créer et inspecter un Backup (8 min)

Créez un backup à la demande de `${LAB1_TABLE}` (rétention 1 jour) — **au choix depuis la Console GCP** (*Tables → `${LAB1_TABLE}` → Create backup*) ou en CLI :

```bash
gcloud bigtable backups create "${LAB1_BACKUP_ID}" \
  --instance="${INSTANCE_ID}" \
  --cluster="${CLUSTER_ID}" \
  --table="${LAB1_TABLE}" \
  --retention-period=1d
```

Inspectez le backup dans l'onglet **Backups** de la Console GCP et en CLI :

```bash
gcloud bigtable backups list \
  --instance="${INSTANCE_ID}" \
  --cluster="${CLUSTER_ID}"
```

**Points à observer dans la Console :**
- Le backup est rattaché à un **cluster** précis (et non à l'instance globale).
- Sa création est quasi instantanée et ne consomme quasiment pas de CPU sur le cluster.
- Notez la date d'expiration, la taille facturée et l'option **Restore** (que nous testerons en pratique dans le Lab 3).
