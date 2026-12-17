#!/usr/bin/env python3
"""Charge un dataset réaliste de catalogue produits dans une table Bigtable.

Row key design : <COUNTRY>#<SPORT>#<MODEL_ID> (ex: FR#running#MOD-00000)
Column families : info, pricing, stock
"""

import argparse
import datetime
import os
import random
import sys
import time
from google.cloud import bigtable

COUNTRIES = ["FR", "ES", "DE", "IT", "UK", "PL"]
SPORTS = [
    "running",
    "cycling",
    "hiking",
    "swimming",
    "tennis",
    "climbing",
    "fitness",
    "camping",
]
BRANDS = ["StrideX", "VeloPeak", "TrailCore", "AquaFlow", "CourtPro", "ApexGrip", "PulseFit", "TerraCamp"]
ADJECTIVES = ["Pro", "Light", "Ultra", "Essential", "Comfort", "Performance", "Trail", "Urban"]
ITEMS = ["Shoes", "Jacket", "Backpack", "Helmet", "Racket", "Shorts", "Tent", "Bottle"]


def build_product_row(table, idx: int, rng: random.Random):
    country = COUNTRIES[idx % len(COUNTRIES)]
    sport = SPORTS[(idx // len(COUNTRIES)) % len(SPORTS)]
    model_id = f"MOD-{idx:05d}"
    row_key = f"{country}#{sport}#{model_id}"

    brand = BRANDS[SPORTS.index(sport)]
    name = f"{brand} {rng.choice(ITEMS)} {rng.choice(ADJECTIVES)} {idx % 900 + 100}"
    price_eur = round(rng.uniform(9.99, 349.99), 2)
    promo_flag = "true" if rng.random() < 0.2 else "false"
    qty_warehouse = rng.randint(0, 5000)
    qty_stores = rng.randint(0, 800)
    status = "IN_STOCK" if (qty_warehouse + qty_stores) > 0 else "OUT_OF_STOCK"
    rating = round(rng.uniform(3.2, 5.0), 1)
    updated_at = datetime.datetime.now(datetime.timezone.utc).isoformat()

    row = table.direct_row(row_key.encode("utf-8"))
    row.set_cell("info", "name", name.encode("utf-8"))
    row.set_cell("info", "brand", brand.encode("utf-8"))
    row.set_cell("info", "sport", sport.encode("utf-8"))
    row.set_cell("info", "rating", str(rating).encode("utf-8"))
    row.set_cell("info", "updated_at", updated_at.encode("utf-8"))

    row.set_cell("pricing", "price_eur", f"{price_eur:.2f}".encode("utf-8"))
    row.set_cell("pricing", "currency", b"EUR")
    row.set_cell("pricing", "promo_flag", promo_flag.encode("utf-8"))

    row.set_cell("stock", "qty_warehouse", str(qty_warehouse).encode("utf-8"))
    row.set_cell("stock", "qty_stores", str(qty_stores).encode("utf-8"))
    row.set_cell("stock", "status", status.encode("utf-8"))
    return row


def main():
    parser = argparse.ArgumentParser(description="Seed e-commerce catalog into Cloud Bigtable.")
    parser.add_argument("--project", default=os.environ.get("PROJECT_ID"), help="GCP Project ID")
    parser.add_argument("--instance", default=os.environ.get("INSTANCE_ID"), help="Bigtable Instance ID")
    parser.add_argument("--table", default=os.environ.get("CATALOG_TABLE"), help="Bigtable Table ID")
    parser.add_argument(
        "--app-profile",
        default=None,
        help="App profile Bigtable optionnel (défaut : profil 'default' de l'instance)",
    )
    parser.add_argument("--rows", type=int, default=2000, help="Nombre de produits à insérer")
    parser.add_argument("--batch-size", type=int, default=200, help="Taille des lots mutate_rows")
    parser.add_argument("--seed", type=int, default=42, help="Graine aléatoire pour reproductibilité")
    args = parser.parse_args()

    if not args.project or not args.instance or not args.table:
        print(
            "Erreur : --project, --instance et --table (ou variables PROJECT_ID, INSTANCE_ID, CATALOG_TABLE) requis.",
            file=sys.stderr,
        )
        sys.exit(1)

    client = bigtable.Client(project=args.project, admin=False)
    instance = client.instance(args.instance)
    table = (
        instance.table(args.table, app_profile_id=args.app_profile)
        if args.app_profile
        else instance.table(args.table)
    )

    rng = random.Random(args.seed)
    start = time.monotonic()
    total_written = 0
    errors = 0

    print(f"Insertion de {args.rows} produits dans {args.project}/{args.instance}/{args.table}...")

    batch = []
    for idx in range(args.rows):
        batch.append(build_product_row(table, idx, rng))
        if len(batch) >= args.batch_size:
            statuses = table.mutate_rows(batch)
            for st in statuses:
                if st.code != 0:
                    errors += 1
            total_written += len(batch)
            batch.clear()
            if total_written % 1000 == 0:
                print(f"  -> {total_written}/{args.rows} lignes écrites...")

    if batch:
        statuses = table.mutate_rows(batch)
        for st in statuses:
            if st.code != 0:
                errors += 1
        total_written += len(batch)

    elapsed = time.monotonic() - start
    rate = total_written / elapsed if elapsed > 0 else 0.0
    print(f"Terminé : {total_written} lignes en {elapsed:.2f}s ({rate:.0f} lignes/s), erreurs={errors}.")
    if errors > 0:
        sys.exit(2)


if __name__ == "__main__":
    main()
