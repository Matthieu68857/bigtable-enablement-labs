#!/usr/bin/env python3
"""Générateur de charge Bigtable pour le Lab 3 (healthy, hotspot, full-scan).

Affiche en temps réel le débit (ops/s) et les latences réelles (p50, p95, p99).
"""

import argparse
import concurrent.futures
import datetime
import os
import random
import statistics
import sys
import threading
import time
from google.cloud import bigtable
from google.cloud.bigtable import row_filters

COUNTRIES = ["FR", "ES", "DE", "IT", "UK", "PL"]
SPORTS = ["running", "cycling", "hiking", "swimming", "tennis", "climbing", "fitness", "camping"]


def percentile(values, pct: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    k = int(round((pct / 100.0) * (len(ordered) - 1)))
    return ordered[k]


def worker(
    mode: str,
    table,
    stop_event: threading.Event,
    latencies_ms: list,
    lock: threading.Lock,
    counters: dict,
    worker_id: int,
):
    rng = random.Random(worker_id * 1000 + int(time.time()))
    seq = 0
    payload = b"X" * 2048  # 2 Ko par écriture pour accentuer la charge en mode hotspot

    while not stop_event.is_set():
        t0 = time.perf_counter()
        try:
            if mode == "healthy":
                # Mix 75% point reads / 25% petits prefix scans (avec filtre 1 cellule/colonne)
                latest_only = row_filters.CellsColumnLimitFilter(1)
                if rng.random() < 0.75:
                    idx = rng.randint(0, 1999)
                    country = COUNTRIES[idx % len(COUNTRIES)]
                    sport = SPORTS[(idx // len(COUNTRIES)) % len(SPORTS)]
                    key = f"{country}#{sport}#MOD-{idx:05d}".encode("utf-8")
                    table.read_row(key, filter_=latest_only)
                else:
                    prefix = f"{rng.choice(COUNTRIES)}#{rng.choice(SPORTS)}#".encode("utf-8")
                    rows = table.read_rows(
                        start_key=prefix,
                        end_key=prefix[:-1] + bytes([prefix[-1] + 1]),
                        filter_=latest_only,
                        limit=10,
                    )
                    for _ in rows:
                        pass

            elif mode == "hotspot":
                # Anti-pattern : clé strictement croissante (timestamp + séquence)
                seq += 1
                ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d%H%M%S%f")
                key = f"{ts}#{worker_id:02d}#{seq:08d}".encode("utf-8")
                row = table.direct_row(key)
                row.set_cell("order", "payload", payload)
                row.set_cell("order", "status", b"CREATED")
                row.commit()

            elif mode == "full-scan":
                # Anti-pattern : scan complet de la table avec filtre sur valeur
                value_filter = row_filters.ValueRegexFilter(b".*Ultra.*")
                rows = table.read_rows(filter_=value_filter)
                for _ in rows:
                    pass

            dt_ms = (time.perf_counter() - t0) * 1000.0
            with lock:
                latencies_ms.append(dt_ms)
                counters["ok"] += 1
        except Exception as exc:  # noqa: BLE001
            with lock:
                counters["err"] += 1
                if counters["err"] <= 5:
                    print(f"[worker {worker_id}] Erreur : {exc}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description="Générateur de charge Bigtable (Lab 3).")
    parser.add_argument("--project", default=os.environ.get("PROJECT_ID"), help="GCP Project ID")
    parser.add_argument("--instance", default=os.environ.get("INSTANCE_ID"), help="Bigtable Instance ID")
    parser.add_argument("--table", required=True, help="Bigtable Table ID")
    parser.add_argument(
        "--mode",
        choices=["healthy", "hotspot", "full-scan"],
        required=True,
        help="Profil de charge à exécuter",
    )
    parser.add_argument(
        "--app-profile",
        default=os.environ.get("APP_PROFILE"),
        help="App profile Bigtable dédié au participant (par défaut : $APP_PROFILE, isole les métriques sur instance partagée)",
    )
    parser.add_argument("--duration", type=int, default=45, help="Durée en secondes (défaut : 45)")
    parser.add_argument("--threads", type=int, default=4, help="Nombre de threads concurrents (défaut : 4)")
    args = parser.parse_args()

    if not args.project or not args.instance:
        print("Erreur : --project et --instance (ou PROJECT_ID / INSTANCE_ID) requis.", file=sys.stderr)
        sys.exit(1)

    if not args.app_profile:
        print(
            "Erreur : --app-profile (ou variable d'environnement APP_PROFILE) est obligatoire "
            "pour ne pas polluer le profil 'default' sur l'instance partagée.\n"
            "Créez d'abord votre app profile (Lab 3 Étape 1) ou sourcez scripts/env.sh.",
            file=sys.stderr,
        )
        sys.exit(1)

    client = bigtable.Client(project=args.project, admin=False)
    instance = client.instance(args.instance)
    table = instance.table(args.table, app_profile_id=args.app_profile)

    print(
        f"Démarrage mode={args.mode} | table={args.table} | app_profile={args.app_profile or 'default'} "
        f"| threads={args.threads} | durée={args.duration}s"
    )

    stop_event = threading.Event()
    lock = threading.Lock()
    latencies_ms: list[float] = []
    counters = {"ok": 0, "err": 0}

    start_time = time.monotonic()
    last_report_time = start_time
    last_ok = 0

    with concurrent.futures.ThreadPoolExecutor(max_workers=args.threads) as pool:
        futures = [
            pool.submit(worker, args.mode, table, stop_event, latencies_ms, lock, counters, i)
            for i in range(args.threads)
        ]

        try:
            while (time.monotonic() - start_time) < args.duration:
                time.sleep(5)
                now = time.monotonic()
                with lock:
                    ok = counters["ok"]
                    err = counters["err"]
                    snapshot = list(latencies_ms[-500:])
                delta_ops = ok - last_ok
                delta_t = now - last_report_time
                qps = delta_ops / delta_t if delta_t > 0 else 0.0
                p50 = percentile(snapshot, 50)
                p95 = percentile(snapshot, 95)
                p99 = percentile(snapshot, 99)
                print(
                    f"[{now - start_time:5.1f}s] ops={ok} ({qps:6.1f} ops/s) | "
                    f"p50={p50:6.1f}ms p95={p95:6.1f}ms p99={p99:6.1f}ms | err={err}"
                )
                last_ok = ok
                last_report_time = now
        except KeyboardInterrupt:
            print("\nInterruption demandée, arrêt des workers...")
        finally:
            stop_event.set()
            for f in futures:
                f.result()

    total_time = time.monotonic() - start_time
    mean_ms = statistics.mean(latencies_ms) if latencies_ms else 0.0
    print("\n=== Résumé ===")
    print(f"Durée réelle : {total_time:.1f}s")
    print(f"Opérations   : {counters['ok']} OK, {counters['err']} erreurs ({counters['ok'] / max(total_time, 0.1):.1f} ops/s)")
    print(
        f"Latence      : moy={mean_ms:.1f}ms | "
        f"p50={percentile(latencies_ms, 50):.1f}ms | "
        f"p95={percentile(latencies_ms, 95):.1f}ms | "
        f"p99={percentile(latencies_ms, 99):.1f}ms"
    )


if __name__ == "__main__":
    main()
