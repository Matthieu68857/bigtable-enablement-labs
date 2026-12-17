#!/usr/bin/env bash
# Charge l'environnement commun des labs, persiste la config dans ~/.bigtable-lab.env
# (survit aux reconnexions Cloud Shell) et configure ~/.cbtrc.
# Usage : source scripts/env.sh

ENV_CACHE="${HOME}/.bigtable-lab.env"

# Si des variables manquent (ex. après reset Cloud Shell), recharge le cache local s'il existe
if [[ ( -z "${PROJECT_ID:-}" || -z "${INSTANCE_ID:-}" || -z "${PARTICIPANT_ID:-}" ) && -f "${ENV_CACHE}" ]]; then
  # shellcheck disable=SC1090
  source "${ENV_CACHE}"
fi

if [[ -z "${PROJECT_ID:-}" || -z "${INSTANCE_ID:-}" || -z "${PARTICIPANT_ID:-}" ]]; then
  echo "Erreur : définissez PROJECT_ID, INSTANCE_ID et PARTICIPANT_ID avant de sourcer scripts/env.sh."
  echo "Exemple (utilisez prenom-initialenom pour éviter les collisions sur instance partagée) :"
  echo "  export PROJECT_ID=\"mon-projet-gcp\""
  echo "  export INSTANCE_ID=\"mon-instance-bigtable\""
  echo "  export CLUSTER_ID=\"mon-cluster-principal\""
  echo "  export PARTICIPANT_ID=\"alice-d\""
  echo "  source scripts/env.sh"
  return 1 2>/dev/null || exit 1
fi

# Normalise PARTICIPANT_ID (minuscules, alphanumérique / tiret) et vérifie le format Bigtable
PARTICIPANT_ID="$(echo "${PARTICIPANT_ID}" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-')"
export PARTICIPANT_ID

if [[ ! "${PARTICIPANT_ID}" =~ ^[a-z0-9][a-z0-9-]*$ ]] || (( ${#PARTICIPANT_ID} > 25 )); then
  echo "Erreur : PARTICIPANT_ID ('${PARTICIPANT_ID}') doit commencer par [a-z0-9], contenir uniquement [a-z0-9-] et faire <= 25 caractères."
  return 1 2>/dev/null || exit 1
fi

# Configure le projet gcloud
gcloud config set project "${PROJECT_ID}" --quiet

# Auto-détecte CLUSTER_ID s'il n'est pas défini
if [[ -z "${CLUSTER_ID:-}" ]]; then
  CLUSTER_ID="$(gcloud bigtable clusters list \
    --instances="${INSTANCE_ID}" \
    --project="${PROJECT_ID}" \
    --format="value(name.basename())" \
    --limit=1 2>/dev/null || true)"
  if [[ -z "${CLUSTER_ID}" ]]; then
    echo "Erreur : impossible de détecter CLUSTER_ID sur l'instance '${INSTANCE_ID}'. Définissez export CLUSTER_ID=\"...\" manuellement."
    return 1 2>/dev/null || exit 1
  fi
fi
export CLUSTER_ID

# Persiste les 4 variables dans ~/.bigtable-lab.env pour survivre aux resets Cloud Shell
{
  printf 'export PROJECT_ID=%q\n' "${PROJECT_ID}"
  printf 'export INSTANCE_ID=%q\n' "${INSTANCE_ID}"
  printf 'export CLUSTER_ID=%q\n' "${CLUSTER_ID}"
  printf 'export PARTICIPANT_ID=%q\n' "${PARTICIPANT_ID}"
} > "${ENV_CACHE}"

# Noms de ressources isolés par participant
export LAB1_TABLE="${PARTICIPANT_ID}-lab1-sandbox"
export CATALOG_TABLE="${PARTICIPANT_ID}-catalog"
export HOTSPOT_TABLE="${PARTICIPANT_ID}-orders-hotspot"
export CMV_ID="${PARTICIPANT_ID}_catalog_stock_by_sport"
export AUTH_VIEW_ID="${PARTICIPANT_ID}_fr_pricing_view"
export APP_PROFILE="${PARTICIPANT_ID}-app"
export DATABOOST_PROFILE="${PARTICIPANT_ID}-databoost"
export LAB3_BACKUP_ID="${PARTICIPANT_ID}-lab3-backup"

# Configure ~/.cbtrc
{
  echo "project = ${PROJECT_ID}"
  echo "instance = ${INSTANCE_ID}"
  if [[ -n "${GOOGLE_APPLICATION_CREDENTIALS:-}" && -f "${GOOGLE_APPLICATION_CREDENTIALS}" ]]; then
    echo "creds = ${GOOGLE_APPLICATION_CREDENTIALS}"
  fi
} > "${HOME}/.cbtrc"

echo "Environnement prêt (instance partagée — toutes vos ressources sont préfixées par '${PARTICIPANT_ID}') :"
echo "  PROJECT_ID     = ${PROJECT_ID}"
echo "  INSTANCE_ID    = ${INSTANCE_ID}"
echo "  CLUSTER_ID     = ${CLUSTER_ID}"
echo "  PARTICIPANT_ID = ${PARTICIPANT_ID}"
echo "  APP_PROFILE    = ${APP_PROFILE}"
echo "  Cache env      = ${ENV_CACHE}"
echo "  ~/.cbtrc       = configuré"
