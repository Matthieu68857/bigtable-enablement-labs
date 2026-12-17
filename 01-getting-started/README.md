# Lab 1 — Prise en main de Bigtable (40 min)

## Objectifs

1. Explorer une instance Bigtable dans la **Console GCP** et en CLI (`gcloud`) : édition, clusters, autoscaling, app profiles.
2. Créer une table sur le **fil rouge Catalogue** (`info`, `pricing`, `stock`) et ses politiques de **garbage collection (GC)** en combinant `cbt` et la Console.
3. Comprendre concrètement la **row key** `<PAYS>#<SPORT>#<MODEL_ID>` (unique index trié lexicographiquement), le versionnement par timestamp et les différents modes de lecture (point read, prefix scan, range scan).
4. Explorer les données et leur historique temporel (`with_history => TRUE`) dans **Bigtable Studio**, puis activer et tester la **deletion protection**.

> **Prérequis :** Assurez-vous d'avoir sourcé `scripts/env.sh` depuis la racine du dépôt (`PROJECT_ID`, `INSTANCE_ID`, `CLUSTER_ID`, `PARTICIPANT_ID`).
>
> **Instance partagée :** L'instance Bigtable est partagée entre tous les participants. L'étape 1 est en **lecture seule** (ne modifiez ni l'instance, ni les clusters, ni l'app profile `default`). Les étapes 2 à 4 travaillent exclusivement sur votre table isolée `${LAB1_TABLE}`.

---

## Étape 1 — Explorer l'instance : Console GCP & CLI (8 min)

### 1.1 Dans la Console GCP

Ouvrez **Google Cloud Console → Bigtable → Instances → `${INSTANCE_ID}`** et relevez :
- L'**édition** de l'instance (**Enterprise** ou **Enterprise Plus**).
- Le nombre de **clusters**, leurs zones/régions et le mode de scaling (**manuel** vs **autoscaling** : min/max de nœuds, cible CPU et cible stockage).
- Les **App profiles** configurés (routage mono-cluster ou multi-cluster, et éventuel profil Data Boost).

### 1.2 Équivalent en CLI (`gcloud`)

Vérifiez que vous retrouvez les mêmes informations depuis Cloud Shell :

Décrire l'instance :

```bash
gcloud bigtable instances describe "${INSTANCE_ID}"
```

Lister les clusters :

```bash
gcloud bigtable clusters list --instances="${INSTANCE_ID}"
```

Lister les app profiles :

```bash
gcloud bigtable app-profiles list --instance="${INSTANCE_ID}"
```

---

## Étape 2 — Tables, Column Families & Garbage Collection (10 min)

Dans Cloud Bigtable, les colonnes sont regroupées en **column families** définies à l'avance. Toutes les column families utilisateur partagent un **même locality group** sur disque, et au sein de chaque ligne d'une SSTable, les cellules sont **regroupées par column family puis triées par qualifier** — ce qui permet de regrouper les politiques de **garbage collection (GC)**, la compression et les types agrégés.

### 2.1 Créer la table catalogue sandbox avec `cbt`

Créez votre table avec deux premières column families du fil rouge :
- `info` : attributs produit stables (on ne garde que la dernière version : `maxversions=1`).
- `pricing` : historique des prix (on garde les 3 dernières versions : `maxversions=3`).

```bash
cbt createtable "${LAB1_TABLE}" \
  "families=info:maxversions=1,pricing:maxversions=3"
```

Vérifiez les column families créées :

```bash
cbt ls "${LAB1_TABLE}"
```

> **Piège DBRE — GC par défaut :** Si vous créez une column family via `cbt`, `gcloud` ou les SDK sans préciser de politique de GC, Bigtable conserve par défaut un **nombre infini de versions sans expiration** (`never`). Pensez toujours à définir explicitement une règle de GC dès la création !

### 2.2 Exercice Console — Ajouter la Column Family `stock` depuis l'UI

1. Dans la Console GCP, ouvrez votre instance puis **Tables → `${LAB1_TABLE}`**.
2. Cliquez sur **Edit table** (ou **Manage column families**).
3. Ajoutez une nouvelle column family nommée `stock` avec une politique de GC basée sur l'âge uniquement : **30 jours** (`maxage=30d`).
4. Sauvegardez, puis vérifiez depuis Cloud Shell que la modification est immédiatement visible :

```bash
cbt ls "${LAB1_TABLE}"
```

> **Réflexe DBRE :** Le garbage collection Bigtable est **asynchrone** (appliqué lors des compactions en arrière-plan). Une cellule expirée ou dépassant `maxversions` peut rester lisible temporairement tant que la compaction n'a pas eu lieu, sauf si la requête applique un filtre (`cells-per-column=1` ou filtre de timestamp).

---

## Étape 3 — Row Keys, Versionnement & Bigtable Studio (14 min)

### 3.1 Qu'est-ce qu'une Row Key ?

Bigtable ne possède **aucun index secondaire natif** : la **row key** est l'unique clé primaire de la table. Toutes les lignes sont stockées **triées par ordre lexicographique (octets)** sur cette clé.

Concevoir une bonne row key consiste donc à placer en préfixe les dimensions sur lesquelles on veut filtrer en lecture rapide. Nous utilisons le format fil rouge de la journée (repris à grande échelle dans le Lab 2) :

```text
<PAYS>#<SPORT>#<MODEL_ID>
Exemples : ES#running#MOD-00042, FR#cycling#MOD-00018, FR#running#MOD-00042, FR#running#MOD-00087
```

### 3.2 Insérer des produits et observer le versionnement

Insérez 4 fiches produits (dont 2 articles `running` en France, 1 `cycling` en France et 1 `running` en Espagne) et écrivez **3 versions horodatées de prix** sur `FR#running#MOD-00042` :

1. Créez le produit `FR#running#MOD-00042` (`info` et `stock`) :

```bash
cbt set "${LAB1_TABLE}" "FR#running#MOD-00042" \
  info:name="StrideX Shoes Pro" \
  info:brand="StrideX" \
  stock:qty_stores="42"
```

2. Écrivez 3 versions successives de `pricing:price_eur` sur `FR#running#MOD-00042` (exécutez-les une par une pour obtenir 3 timestamps distincts) :

```bash
cbt set "${LAB1_TABLE}" "FR#running#MOD-00042" pricing:price_eur="39.99"
```

```bash
cbt set "${LAB1_TABLE}" "FR#running#MOD-00042" pricing:price_eur="34.99"
```

```bash
cbt set "${LAB1_TABLE}" "FR#running#MOD-00042" pricing:price_eur="29.99"
```

3. Insérez les autres produits (un 2e `running` FR, un `cycling` FR et un `running` ES) :

```bash
cbt set "${LAB1_TABLE}" "FR#running#MOD-00087" \
  info:name="StrideX Ultra" info:brand="StrideX" pricing:price_eur="149.99" stock:qty_stores="8"
```

```bash
cbt set "${LAB1_TABLE}" "FR#cycling#MOD-00018" \
  info:name="VeloPeak Light" info:brand="VeloPeak" pricing:price_eur="799.00" pricing:promo="-15%" stock:qty_stores="12"
```

```bash
cbt set "${LAB1_TABLE}" "ES#running#MOD-00042" \
  info:name="StrideX Shoes Pro" info:brand="StrideX" pricing:price_eur="31.99" stock:qty_stores="27"
```

*(Notez au passage le caractère **sparse** : seul `FR#cycling#MOD-00018` porte le qualifier `pricing:promo` ; sur les autres lignes, cette cellule n'existe pas et consomme **0 octet**.)*

### 3.3 Tester les différents modes de lecture

1. **Point read exact** (le plus rapide) :

```bash
cbt lookup "${LAB1_TABLE}" "FR#running#MOD-00042"
```

2. **Prefix scan par pays + sport** (retourne `MOD-00042` et `MOD-00087` uniquement) :

```bash
cbt read "${LAB1_TABLE}" prefix="FR#running#" cells-per-column=1
```

3. **Prefix scan par pays** (retourne `FR#cycling#` + `FR#running#`, mais pas `ES#`) :

```bash
cbt read "${LAB1_TABLE}" prefix="FR#" cells-per-column=1
```

4. **Range scan borné** (attention : la borne `end` est exclusive !) :

```bash
cbt read "${LAB1_TABLE}" start="ES#running#MOD-00042" end="FR#running#MOD-00042" cells-per-column=1
```

**Mini-défi versionnement :** Mettez à jour `info:name="StrideX Shoes Pro v2"` sur `FR#running#MOD-00042` puis comparez `cbt lookup "${LAB1_TABLE}" "FR#running#MOD-00042"` avec et sans `cells-per-column=1`. Pourquoi voit-on potentiellement encore l'ancienne valeur `"StrideX Shoes Pro"` juste après l'écriture malgré `maxversions=1` ?

### 3.4 Exercice Console — Explorer dans Bigtable Studio et insérer via CLI

1. Dans la Console GCP, ouvrez **Bigtable Studio** : dans le panneau de gauche (**Object Explorer**), repérez votre table `${LAB1_TABLE}` puis ouvrez un onglet **Query Builder** (ou **Editor** SQL).
2. Exécutez la requête suivante dans l'onglet **Editor** (remplacez `<LAB1_TABLE>` par `echo "${LAB1_TABLE}"` ; cochez **Allow table scans** si demandé) — ou cliquez simplement sur **Run** dans le **Query Builder** :

```sql
SELECT * FROM `<LAB1_TABLE>`;
```

3. Vérifiez l'ordre lexicographique des clés : `ES#running#MOD-00042` apparaît **avant** `FR#cycling#MOD-00018`, lui-même avant `FR#running#MOD-00042`. Activez le bouton **Show timestamps** dans le panneau de résultats (ou inspectez la ligne dans le Query Builder) pour visualiser les horodatages.
4. *(Bigtable Studio est un outil de lecture/exploration : l'insertion de données se fait via CLI ou SDK.)* Ajoutez un nouveau produit `FR#hiking#MOD-00104` depuis Cloud Shell, puis relancez la requête dans **Bigtable Studio** et observez sa position exacte entre `FR#cycling#` et `FR#running#` :

```bash
cbt set "${LAB1_TABLE}" "FR#hiking#MOD-00104" \
  info:name="TrailCore Backpack" \
  pricing:price_eur="59.99"
```

Vérifiez sa position dans le préfixe `FR#` :

```bash
cbt read "${LAB1_TABLE}" prefix="FR#" cells-per-column=1
```

---

## Étape 4 — Historique temporel SQL (`with_history`) & Deletion Protection (8 min)

### 4.1 Lire l'historique des versions en GoogleSQL

Par défaut, GoogleSQL ne retourne que la **dernière version** de chaque cellule. Pour inspecter les 3 versions successives de `pricing:price_eur` (`29.99`, `34.99`, `39.99`) avec leurs timestamps, utilisez l'argument de table `with_history => TRUE` dans **Bigtable Studio → Editor** :

```sql
SELECT
  CAST(_key AS STRING) AS product_key,
  CAST(pricing['price_eur'][0].value AS STRING) AS current_price,
  pricing['price_eur'][0].timestamp AS current_ts,
  CAST(pricing['price_eur'][1].value AS STRING) AS previous_price,
  pricing['price_eur'] AS full_price_history
FROM `<LAB1_TABLE>`(with_history => TRUE)
WHERE _key = b'FR#running#MOD-00042';
```

Comparez avec le CLI :

Toutes les versions encore présentes avant compaction :

```bash
cbt lookup "${LAB1_TABLE}" "FR#running#MOD-00042" columns=pricing:price_eur
```

Uniquement la version la plus récente (réflexe applicatif) :

```bash
cbt lookup "${LAB1_TABLE}" "FR#running#MOD-00042" columns=pricing:price_eur cells-per-column=1
```

### 4.2 Réflexe sécurité Day-1 : Deletion Protection

En production, toute table critique doit activer la **deletion protection** pour empêcher toute suppression accidentelle de la table (ou de l'instance parente). Testez le comportement sur `${LAB1_TABLE}` :

1. Activez la protection contre la suppression :

```bash
gcloud bigtable instances tables update "${LAB1_TABLE}" \
  --instance="${INSTANCE_ID}" \
  --deletion-protection
```

2. Vérifiez le flag `deletionProtection: true` :

```bash
gcloud bigtable instances tables describe "${LAB1_TABLE}" \
  --instance="${INSTANCE_ID}"
```

3. Tentez une suppression (doit être refusée par Bigtable !) :

```bash
cbt deletetable "${LAB1_TABLE}" || echo "Suppression bloquée par deletionProtection (comportement attendu)"
```

4. Désactivez la protection pour permettre le nettoyage en fin de journée :

```bash
gcloud bigtable instances tables update "${LAB1_TABLE}" \
  --instance="${INSTANCE_ID}" \
  --no-deletion-protection
```

> **Réflexe DBRE :** `deletionProtection` bloque également la suppression de l'instance tant qu'une table protégée existe. En cas de suppression accidentelle d'une table non protégée (hors CMEK), Bigtable permet de la restaurer pendant ~7 jours via `gcloud bigtable instances tables undelete`. *(Les backups & restores complets seront pratiqués au Lab 3 après le Module 3.)*
