# Bigtable Enablement Labs

Travaux pratiques conçus pour une journée d'enablement **Google Cloud Bigtable** orientée DBRE / exploitation : prise en main du moteur, modélisation et GoogleSQL, puis diagnostic de performance et réflexes Day-2.

Les labs sont prévus pour être exécutés directement depuis **Google Cloud Shell** sur une instance Bigtable **déjà existante** (partagée ou dédiée) ou créée manuellement en console.

## Prérequis

- Un projet Google Cloud avec une instance Bigtable active (idéalement **2 clusters** et édition **Enterprise Plus** pour tester le failover multi-cluster, Tiered Storage et Data Boost).
- Les rôles IAM recommandés sur le projet :
  - `roles/bigtable.admin` (ou `roles/bigtable.user` + droits d'administration sur l'instance)
  - `roles/monitoring.viewer` (pour Cloud Monitoring, Access Patterns et Key Visualizer)
- **Cloud Shell** (inclut `gcloud`, `cbt` et `python3`).

## Démarrage rapide (5 min)

```bash
git clone https://github.com/Matthieu68857/bigtable-enablement-labs.git
cd bigtable-enablement-labs
```

Définissez vos variables d'environnement (remplacez les valeurs par les vôtres — choisissez un `PARTICIPANT_ID` court et unique en minuscules, ex. vos initiales, afin d'isoler vos tables sur une instance partagée) :

```bash
export PROJECT_ID="mon-projet-gcp"
export INSTANCE_ID="mon-instance-bigtable"
export CLUSTER_ID="mon-cluster-principal"
export PARTICIPANT_ID="jdoe"

source scripts/env.sh
```

Installez le SDK Python pour les Labs 2 et 3 :

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

## Programme des labs

| Lab | Durée | Dossier | Objectifs |
| :--- | :--- | :--- | :--- |
| **Lab 1** | 40 min | [01-getting-started/](01-getting-started/README.md) | Prise en main console, `gcloud` et `cbt` : clusters, autoscaling, app profiles, tables, column families, garbage collection, versionnement, IAM et backup |
| **Lab 2** | 50 min | [02-schema-and-sql/](02-schema-and-sql/README.md) | Modélisation d'un catalogue e-commerce, ingestion batch Python, Data API vs GoogleSQL, Continuous Materialized View et Authorized View |
| **Lab 3** | 60 min | [03-ops-and-troubleshooting/](03-ops-and-troubleshooting/README.md) | Simulation d'incidents (hotspotting, full scans), diagnostic via Cloud Monitoring / Access Patterns / Key Visualizer, isolation Data Boost, failover et restore |

## Nettoyage en fin de journée

Pour supprimer proprement toutes les tables, vues, app profiles et backups créés avec votre préfixe `${PARTICIPANT_ID}` :

```bash
bash scripts/cleanup.sh
```
