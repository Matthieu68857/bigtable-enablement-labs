#!/usr/bin/env bash
set -euo pipefail

# Supprime toutes les ressources créées avec le préfixe PARTICIPANT_ID.
ENV_CACHE="${HOME}/.bigtable-lab.env"
if [[ ( -z "${PROJECT_ID:-}" || -z "${INSTANCE_ID:-}" || -z "${PARTICIPANT_ID:-}" ) && -f "${ENV_CACHE}" ]]; then
  # shellcheck disable=SC1090
  source "${ENV_CACHE}"
fi

if [[ -z "${PROJECT_ID:-}" || -z "${INSTANCE_ID:-}" || -z "${PARTICIPANT_ID:-}" ]]; then
  echo "Erreur : sourcez d'abord scripts/env.sh (PROJECT_ID, INSTANCE_ID, PARTICIPANT_ID requis)." >&2
  exit 1
fi

# Reconstruit les noms de ressources si le script est exécuté après un simple reload du cache
LAB1_TABLE="${LAB1_TABLE:-${PARTICIPANT_ID}-lab1-sandbox}"
CATALOG_TABLE="${CATALOG_TABLE:-${PARTICIPANT_ID}-catalog}"
HOTSPOT_TABLE="${HOTSPOT_TABLE:-${PARTICIPANT_ID}-orders-hotspot}"
CMV_ID="${CMV_ID:-${PARTICIPANT_ID}_catalog_stock_by_sport}"
AUTH_VIEW_ID="${AUTH_VIEW_ID:-${PARTICIPANT_ID}_fr_pricing_view}"
APP_PROFILE="${APP_PROFILE:-${PARTICIPANT_ID}-app}"
DATABOOST_PROFILE="${DATABOOST_PROFILE:-${PARTICIPANT_ID}-databoost}"
LAB3_BACKUP_ID="${LAB3_BACKUP_ID:-${PARTICIPANT_ID}-lab3-backup}"

echo "Nettoyage des ressources Bigtable pour le participant '${PARTICIPANT_ID}'..."

# 1. Materialized View (la suppression côté Bigtable est asynchrone : on attend la disparition
#    effective de la CMV avant de supprimer la table source, sinon DeleteTable échoue sur référence active)
echo "- Suppression Materialized View (${CMV_ID})..."
if gcloud bigtable materialized-views describe "${CMV_ID}" \
  --instance="${INSTANCE_ID}" \
  --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud bigtable materialized-views delete "${CMV_ID}" \
    --instance="${INSTANCE_ID}" \
    --project="${PROJECT_ID}" \
    --quiet

  echo "  Attente de la fin de suppression asynchrone de la CMV (max 60s)..."
  for _ in $(seq 1 20); do
    if ! gcloud bigtable materialized-views describe "${CMV_ID}" \
      --instance="${INSTANCE_ID}" \
      --project="${PROJECT_ID}" >/dev/null 2>&1; then
      break
    fi
    sleep 3
  done
else
  echo "  (non trouvée, ignorée)"
fi

# 2. Authorized View
echo "- Suppression Authorized View (${AUTH_VIEW_ID})..."
if gcloud bigtable authorized-views describe "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}" \
  --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud bigtable authorized-views delete "${AUTH_VIEW_ID}" \
    --instance="${INSTANCE_ID}" \
    --table="${CATALOG_TABLE}" \
    --project="${PROJECT_ID}" \
    --quiet
else
  echo "  (non trouvée, ignorée)"
fi

# 3. Désactive la deletion protection sur la table Lab 1 si elle est restée activée
echo "- Vérification deletion protection sur ${LAB1_TABLE}..."
gcloud bigtable instances tables update "${LAB1_TABLE}" \
  --instance="${INSTANCE_ID}" \
  --project="${PROJECT_ID}" \
  --no-deletion-protection \
  --quiet 2>/dev/null || true

# 4. Tables (Lab 1, Lab 2, Lab 3 + éventuelle table restaurée)
for tbl in "${LAB1_TABLE}" "${CATALOG_TABLE}" "${HOTSPOT_TABLE}" "${CATALOG_TABLE}-restored"; do
  echo "- Suppression table (${tbl})..."
  if ! gcloud bigtable instances tables describe "${tbl}" \
    --instance="${INSTANCE_ID}" \
    --project="${PROJECT_ID}" >/dev/null 2>&1; then
    echo "  (non trouvée, ignorée)"
    continue
  fi

  deleted=false
  for attempt in 1 2 3 4 5; do
    if err_msg="$(cbt deletetable "${tbl}" 2>&1)"; then
      deleted=true
      break
    fi
    if [[ "${err_msg}" == *"NotFound"* || "${err_msg}" == *"not found"* ]]; then
      deleted=true
      break
    fi
    echo "  Tentative ${attempt}/5 échouée pour ${tbl} (${err_msg}) — nouvelle tentative dans 5s..." >&2
    sleep 5
  done
  if [[ "${deleted}" != "true" ]]; then
    echo "  ATTENTION : impossible de supprimer la table '${tbl}'. Vérifiez les vues/protections restantes." >&2
  fi
done

# 5. App profiles (ne touche jamais le profil 'default')
for profile in "${APP_PROFILE}" "${DATABOOST_PROFILE}"; do
  echo "- Suppression app profile (${profile})..."
  if gcloud bigtable app-profiles describe "${profile}" \
    --instance="${INSTANCE_ID}" \
    --project="${PROJECT_ID}" >/dev/null 2>&1; then
    gcloud bigtable app-profiles delete "${profile}" \
      --instance="${INSTANCE_ID}" \
      --project="${PROJECT_ID}" \
      --force \
      --quiet
  else
    echo "  (non trouvé, ignoré)"
  fi
done

# 6. Backup Lab 3 (si CLUSTER_ID est défini)
if [[ -n "${CLUSTER_ID:-}" ]]; then
  echo "- Suppression backup (${LAB3_BACKUP_ID})..."
  if gcloud bigtable backups describe "${LAB3_BACKUP_ID}" \
    --instance="${INSTANCE_ID}" \
    --cluster="${CLUSTER_ID}" \
    --project="${PROJECT_ID}" >/dev/null 2>&1; then
    gcloud bigtable backups delete "${LAB3_BACKUP_ID}" \
      --instance="${INSTANCE_ID}" \
      --cluster="${CLUSTER_ID}" \
      --project="${PROJECT_ID}" \
      --quiet
  else
    echo "  (non trouvé, ignoré)"
  fi
fi

echo "Nettoyage terminé."
