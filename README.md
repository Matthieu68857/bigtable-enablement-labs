# Bigtable Enablement Labs

Travaux pratiques conçus pour une journée d'enablement **Google Cloud Bigtable** orientée DBRE / exploitation : prise en main du moteur, modélisation et GoogleSQL, puis diagnostic de performance et réflexes Day-2.

Les labs sont prévus pour être exécutés directement depuis **Google Cloud Shell** sur **une instance Bigtable partagée unique** (~12 participants en parallèle) ou sur une instance dédiée.

## Prérequis

- Un projet Google Cloud avec une instance Bigtable active :
  - **Édition Enterprise Plus** (requise pour exécuter des requêtes **GoogleSQL sur Data Boost** depuis Bigtable Studio au Lab 3).
  - Idéalement **2 clusters** (pour tester le failover multi-cluster et observer la réplication), avec **≥ 2 nœuds par cluster** (idéalement **3 nœuds**) afin que l'écart entre `cpu_load` (moyenne) et `cpu_load_hottest_node` soit visible lors du test de hotspotting.
- Les rôles IAM requis sur le projet :
  - `roles/bigtable.admin` (administration des tables, vues, app profiles, backups et lecture/écriture des données)
  - `roles/monitoring.viewer` (pour System insights / Cloud Monitoring et Access Patterns)
- **Cloud Shell** (inclut `gcloud`, `cbt` et `python3`).

## Règles sur instance partagée

Tous les participants partagent la **même instance Bigtable**. Pour travailler sereinement sans interférer les uns avec les autres :

- **Choisissez un `PARTICIPANT_ID` unique** au format `prenom-initialenom` en minuscules (ex. `alice-d`, `thomas-l`) afin d'éviter toute collision de prénom.
- **Ne modifiez jamais** la configuration de l'instance, des clusters ni l'app profile `default`.
- **Ne touchez qu'aux ressources préfixées par votre `${PARTICIPANT_ID}`** (tables, vues, app profiles et backups du Lab 3).
- **Utilisez votre app profile dédié (`${APP_PROFILE}`)** au Lab 3 pour isoler vos métriques dans **System insights** (onglet *Application Profiles*) et **Access Patterns** (*Group by: App profile*).
- **Nettoyez vos ressources** en fin de journée avec `bash scripts/cleanup.sh`.

## Démarrage rapide (5 min)

Clonez le dépôt :

```bash
git clone https://github.com/Matthieu68857/bigtable-enablement-labs.git
```

Placez-vous dans le répertoire du projet :

```bash
cd bigtable-enablement-labs
```

Définissez vos variables d'environnement une par une (remplacez les valeurs par les vôtres — utilisez `prenom-initialenom` en minuscules pour `PARTICIPANT_ID` afin d'isoler toutes vos ressources sur l'instance partagée) :

```bash
export PROJECT_ID="mon-projet-gcp"
```

```bash
export INSTANCE_ID="mon-instance-bigtable"
```

```bash
export CLUSTER_ID="mon-cluster-principal"
```

```bash
export PARTICIPANT_ID="alice-d"
```

Chargez ensuite le script d'environnement :

```bash
source scripts/env.sh
```

Installez le SDK Python pour les Labs 2 et 3 :

1. Créez l'environnement virtuel :

```bash
python3 -m venv .venv
```

2. Activez-le :

```bash
source .venv/bin/activate
```

3. Installez les dépendances :

```bash
pip install -r requirements.txt
```

## Programme des labs

| Lab | Durée | Dossier | Objectifs |
| :--- | :--- | :--- | :--- |
| **Lab 1** | 40 min | [01-getting-started/](01-getting-started/README.md) | Prise en main Console, `gcloud` et `cbt` : clusters, autoscaling, tables, column families, GC, row keys, Bigtable Studio (`with_history`) et deletion protection |
| **Lab 2 — Partie 1** | 30 min | [02-schema-and-sql/](02-schema-and-sql/README.md#partie-1--modélisation-ingestion-et-googlesql-30-min--avant-le-rex) | Modélisation d'un catalogue e-commerce, table avec pre-splits, ingestion batch Python, Data API vs GoogleSQL |
| **Lab 2 — Partie 2** | 15 min | [02-schema-and-sql/](02-schema-and-sql/README.md#partie-2--continuous-materialized-views-et-authorized-views-15-min--après-le-rex) | Continuous Materialized View (agrégats temps réel) et Authorized View (isolation multi-tenant) |
| **Lab 3** | 55 min | [03-ops-and-troubleshooting/](03-ops-and-troubleshooting/README.md) | Simulation d'incidents (hotspotting, full scans), diagnostic isolé (System insights, Access Patterns, `cbt include-stats=full`, Query Plan), Data Boost, failover et backup/restore |

## Nettoyage en fin de journée

Pour supprimer proprement toutes les tables, vues, app profiles et backups créés avec votre préfixe `${PARTICIPANT_ID}` :

```bash
bash scripts/cleanup.sh
```
