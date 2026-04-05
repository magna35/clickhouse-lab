#!/usr/bin/env python3
"""
Generate and ingest synthetic log entries into ClickHouse.
Works with both Docker and K8s setups -- just change host/port.
"""

import argparse
import random
import time
from datetime import datetime, timedelta

try:
    import clickhouse_connect
    USE_HTTP = True
except ImportError:
    USE_HTTP = False

SERVICES = ["auth-svc", "api-gw", "order-svc", "payment-svc", "user-svc",
            "search-svc", "notification-svc", "billing-svc"]
HOSTS = [f"host-{i:02d}" for i in range(1, 21)]
LOG_LEVELS = ["DEBUG", "INFO", "WARN", "ERROR", "FATAL"]
LOG_LEVEL_WEIGHTS = [10, 50, 20, 15, 5]

MESSAGES = {
    "DEBUG": [
        "Cache hit for key={key}", "DB query took {ms}ms", "Retry attempt {n}/3",
        "Connection pool size: {n}", "GC pause: {ms}ms",
    ],
    "INFO": [
        "Request processed in {ms}ms", "User {uid} logged in",
        "Order {oid} created successfully", "Health check passed",
        "Deployed version v2.{n}.{patch}", "Batch job completed: {n} records",
    ],
    "WARN": [
        "High memory usage: {pct}%", "Slow query detected: {ms}ms",
        "Rate limit approaching for client {uid}", "Certificate expires in {n} days",
        "Disk usage at {pct}%",
    ],
    "ERROR": [
        "Connection refused to downstream service", "Timeout after {ms}ms",
        "Failed to parse request body: invalid JSON",
        "Authentication failed for user {uid}", "Database deadlock detected",
    ],
    "FATAL": [
        "Out of memory - shutting down", "Unrecoverable state corruption",
        "TLS handshake failure - cert revoked", "Panic in goroutine: nil pointer",
    ],
}


def generate_message(level: str) -> str:
    template = random.choice(MESSAGES[level])
    return template.format(
        key=f"user:{random.randint(1000,9999)}",
        ms=random.randint(1, 5000),
        n=random.randint(1, 100),
        patch=random.randint(0, 99),
        uid=f"u{random.randint(10000,99999)}",
        oid=f"ORD-{random.randint(100000,999999)}",
        pct=random.randint(70, 99),
    )


def generate_batch(batch_size: int, base_time: datetime) -> list[tuple]:
    rows = []
    for _ in range(batch_size):
        ts = base_time - timedelta(seconds=random.randint(0, 86400 * 90))
        level = random.choices(LOG_LEVELS, weights=LOG_LEVEL_WEIGHTS, k=1)[0]
        rows.append((
            ts,
            random.choice(SERVICES),
            random.choice(HOSTS),
            level,
            generate_message(level),
        ))
    return rows


def ingest_via_http(host: str, port: int, total: int, batch_size: int):
    client = clickhouse_connect.get_client(host=host, port=port)
    now = datetime.now()
    inserted = 0

    print(f"Ingesting {total:,} rows via HTTP to {host}:{port} ...")
    start = time.time()

    while inserted < total:
        current_batch = min(batch_size, total - inserted)
        rows = generate_batch(current_batch, now)
        client.insert(
            "logs",
            rows,
            column_names=["timestamp", "service_name", "host", "log_level", "message"],
        )
        inserted += current_batch
        if inserted % 100_000 == 0:
            elapsed = time.time() - start
            rate = inserted / elapsed
            print(f"  {inserted:>10,} rows  ({rate:,.0f} rows/sec)")

    elapsed = time.time() - start
    print(f"Done. {inserted:,} rows in {elapsed:.1f}s ({inserted/elapsed:,.0f} rows/sec)")


def ingest_via_native_query(host: str, port: int, total: int, batch_size: int):
    """Fallback: use clickhouse-client INSERT ... SELECT from numbers()"""
    import subprocess

    print(f"Ingesting {total:,} rows via clickhouse-client native to {host}:{port} ...")
    start = time.time()

    query = f"""
    INSERT INTO logs
    SELECT
        now() - toIntervalSecond(rand() % (86400 * 90)),
        arrayElement(
            ['auth-svc','api-gw','order-svc','payment-svc','user-svc',
             'search-svc','notification-svc','billing-svc'],
            (rand() % 8) + 1
        ),
        concat('host-', leftPad(toString((rand() % 20) + 1), 2, '0')),
        arrayElement(['DEBUG','INFO','WARN','ERROR','FATAL'], (rand() % 5) + 1),
        concat('Log message #', toString(number), ' service=', toString(rand() % 100))
    FROM numbers({total})
    """

    result = subprocess.run(
        ["clickhouse-client", "--host", host, "--port", str(port), "--query", query],
        capture_output=True, text=True,
    )

    if result.returncode != 0:
        print(f"Error: {result.stderr}")
        return

    elapsed = time.time() - start
    print(f"Done. {total:,} rows in {elapsed:.1f}s ({total/elapsed:,.0f} rows/sec)")


def main():
    parser = argparse.ArgumentParser(description="Ingest synthetic logs into ClickHouse")
    parser.add_argument("--host", default="127.0.0.1", help="ClickHouse host")
    parser.add_argument("--port", type=int, default=8123, help="ClickHouse HTTP port")
    parser.add_argument("--native-port", type=int, default=None,
                        help="Use native port with clickhouse-client instead of HTTP")
    parser.add_argument("--rows", type=int, default=1_000_000, help="Total rows to insert")
    parser.add_argument("--batch-size", type=int, default=50_000, help="Rows per batch")
    args = parser.parse_args()

    if args.native_port:
        ingest_via_native_query(args.host, args.native_port, args.rows, args.batch_size)
    elif USE_HTTP:
        ingest_via_http(args.host, args.port, args.rows, args.batch_size)
    else:
        print("clickhouse-connect not installed. Falling back to clickhouse-client native.")
        ingest_via_native_query(args.host, 9000, args.rows, args.batch_size)

    # Verify counts
    if args.native_port:
        import subprocess
        for p in [args.native_port]:
            r = subprocess.run(
                ["clickhouse-client", "--host", args.host, "--port", str(p),
                 "--query", "SELECT count() FROM logs"],
                capture_output=True, text=True,
            )
            print(f"  Node {args.host}:{p} -> {r.stdout.strip()} rows")
    elif USE_HTTP:
        client = clickhouse_connect.get_client(host=args.host, port=args.port)
        count = client.query("SELECT count() FROM logs").first_row[0]
        print(f"  Verified count on {args.host}:{args.port} -> {count:,} rows")


if __name__ == "__main__":
    main()
