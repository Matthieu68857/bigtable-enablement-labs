#!/usr/bin/env bash
# Charge l'environnement commun des labs et configure ~/.cbtrc.
# Usage : source scripts/env.sh

if [[ -z "${PROJECT_ID:-}" || -z "${INSTANCE_ID:-}" || -z "${PARTICIPANT_ID:-}" ]]; then
  echo "Erreur : définissez PROJECT_ID, INSTANCE_ID et PARTICIPANT_ID avant de sourcer scripts/env.sh."
  echo "Exemple :"
  echo "  export PROJECT_ID=\"mon-projet-gcp\""
  echo "  export INSTANCE_ID=\"mon-instance-bigtable\""
  echo "  export CLUSTER_ID=\"mon-cluster-principal\""
  echo "  export PARTICIPANT_ID=\"jdoe\""
  echo "  source scripts/env.sh"
  return 1 2>/dev/null || exit 1
fi

# Normalise PARTICIPANT_ID (minuscules, alphanumérique / tiret)
export PARTICIPANT_ID
PARTICIPANT_ID="$(echo "${PARTICIPANT_ID}" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-')"

# Noms de ressources isolés par participant
export LAB1_TABLE="${PARTICIPANT_ID}-lab1-sandbox"
export CATALOG_TABLE="${PARTICIPANT_ID}-catalog"
export HOTSPOT_TABLE="${PARTICIPANT_ID}-orders-hotspot"
export CMV_ID="${PARTICIPANT_ID}_catalog_stock_by_sport"
export AUTH_VIEW_ID="${PARTICIPANT_ID}_fr_pricing_view"
export DATABOOST_PROFILE="${PARTICIPANT_ID}-databoost"
export FAILOVER_PROFILE="${PARTICIPANT_ID}-app-routing"
export LAB1_BACKUP_ID="${PARTICIPANT_ID}-lab1-backup"
export LAB3_BACKUP_ID="${PARTICIPANT_ID}-lab3-backup"

# Configure gcloud et ~/.cbtrc
gcloud config set project "${PROJECT_ID}" --quiet

cat > "${HOME}/.cbtrc" <<EOF
project = ${PROJECT_ID}
instance = ${INSTANCE_ID}
EOF

echo "Environnement prêt :"
echo "  PROJECT_ID     = ${PROJECT_ID}"
echo "  INSTANCE_ID    = ${INSTANCE_ID}"
echo "  CLUSTER_ID     = ${CLUSTER_ID:-<non défini>}"
echo "  PARTICIPANT_ID = ${PARTICIPANT_ID}"
echo "  ~/.cbtrc       = configuré"
