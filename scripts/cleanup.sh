#!/usr/bin/env bash
set -euo pipefail

# Supprime toutes les ressources créées avec le préfixe PARTICIPANT_ID.
if [[ -z "${PROJECT_ID:-}" || -z "${INSTANCE_ID:-}" || -z "${PARTICIPANT_ID:-}" ]]; then
  echo "Erreur : sourcez d'abord scripts/env.sh (PROJECT_ID, INSTANCE_ID, PARTICIPANT_ID requis)."
  exit 1
fi

echo "Nettoyage des ressources Bigtable pour le participant '${PARTICIPANT_ID}'..."

# 1. Materialized View
echo "- Suppression Materialized View (${CMV_ID})..."
gcloud bigtable materialized-views delete "${CMV_ID}" \
  --instance="${INSTANCE_ID}" \
  --project="${PROJECT_ID}" \
  --quiet 2>/dev/null || true

# 2. Authorized View
echo "- Suppression Authorized View (${AUTH_VIEW_ID})..."
gcloud bigtable authorized-views delete "${AUTH_VIEW_ID}" \
  --instance="${INSTANCE_ID}" \
  --table="${CATALOG_TABLE}" \
  --project="${PROJECT_ID}" \
  --quiet 2>/dev/null || true

# 3. Tables (Lab 1, Lab 2, Lab 3 + éventuelle table restaurée)
for tbl in "${LAB1_TABLE}" "${CATALOG_TABLE}" "${HOTSPOT_TABLE}" "${CATALOG_TABLE}-restored"; do
  echo "- Suppression table (${tbl})..."
  cbt deletetable "${tbl}" 2>/dev/null || true
done

# 4. App profiles
for profile in "${DATABOOST_PROFILE}" "${FAILOVER_PROFILE}"; do
  echo "- Suppression app profile (${profile})..."
  gcloud bigtable app-profiles delete "${profile}" \
    --instance="${INSTANCE_ID}" \
    --project="${PROJECT_ID}" \
    --force \
    --quiet 2>/dev/null || true
done

# 5. Backups (si CLUSTER_ID est défini)
if [[ -n "${CLUSTER_ID:-}" ]]; then
  for bkp in "${LAB1_BACKUP_ID}" "${LAB3_BACKUP_ID}"; do
    echo "- Suppression backup (${bkp})..."
    gcloud bigtable backups delete "${bkp}" \
      --instance="${INSTANCE_ID}" \
      --cluster="${CLUSTER_ID}" \
      --project="${PROJECT_ID}" \
      --quiet 2>/dev/null || true
  done
fi

echo "Nettoyage terminé."
