-- ============================================================================
-- Lab 2 : Requêtes GoogleSQL pour Bigtable Studio
-- Remplacez <CATALOG_TABLE> par la valeur de echo "${CATALOG_TABLE}"
-- Remplacez <CMV_ID> par la valeur de echo "${CMV_ID}"
-- ============================================================================

-- 1. Point Read : lire une fiche produit exacte
SELECT
  CAST(_key AS STRING) AS product_key,
  CAST(info['name'] AS STRING) AS product_name,
  CAST(info['brand'] AS STRING) AS brand,
  CAST(CAST(pricing['price_eur'] AS STRING) AS FLOAT64) AS price_eur,
  CAST(CAST(stock['qty_warehouse'] AS STRING) AS INT64) AS qty_warehouse
FROM `<CATALOG_TABLE>`
WHERE _key = b'FR#running#MOD-00000';

-- 2. Prefix Range Scan : produits running en France
SELECT
  CAST(_key AS STRING) AS product_key,
  CAST(info['name'] AS STRING) AS product_name,
  CAST(CAST(pricing['price_eur'] AS STRING) AS FLOAT64) AS price_eur,
  CAST(stock['status'] AS STRING) AS stock_status
FROM `<CATALOG_TABLE>`
WHERE _key LIKE b'FR#running#%'
LIMIT 20;

-- 3. Filtrage typé : produits en promotion à moins de 50 EUR en France
SELECT
  CAST(_key AS STRING) AS product_key,
  CAST(info['name'] AS STRING) AS product_name,
  CAST(CAST(pricing['price_eur'] AS STRING) AS FLOAT64) AS price_eur
FROM `<CATALOG_TABLE>`
WHERE _key LIKE b'FR#%'
  AND CAST(pricing['promo_flag'] AS STRING) = 'true'
  AND CAST(CAST(pricing['price_eur'] AS STRING) AS FLOAT64) < 50.0
ORDER BY price_eur ASC
LIMIT 25;

-- 4. Agrégation analytique : résumé par sport en France
SELECT
  CAST(info['sport'] AS STRING) AS sport,
  COUNT(1) AS nb_products,
  ROUND(AVG(CAST(CAST(pricing['price_eur'] AS STRING) AS FLOAT64)), 2) AS avg_price_eur,
  SUM(CAST(CAST(stock['qty_warehouse'] AS STRING) AS INT64)) AS total_warehouse_stock
FROM `<CATALOG_TABLE>`
WHERE _key LIKE b'FR#%'
GROUP BY sport
ORDER BY nb_products DESC;

-- 5. Interroger la Continuous Materialized View (après Étapes 4–5)
SELECT
  country,
  sport,
  product_count,
  total_warehouse_stock
FROM `<CMV_ID>`
ORDER BY country, sport;
