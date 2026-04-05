#!/usr/bin/env python3
"""
Pushes synthetic log entries to kafka. CH picks them up
via the Kafka engine table + materialized view.
"""

import argparse
import json
import random
import time
from datetime import datetime, timedelta

try:
    from kafka import KafkaProducer
except ImportError:
    print("ERROR: kafka-python not installed. Run: pip3 install kafka-python-ng")
    exit(1)

SERVICES = ["auth-svc", "api-gw", "order-svc", "payment-svc", "user-svc",
            "search-svc", "notification-svc", "billing-svc"]
HOSTS = [f"host-{i:02d}" for i in range(1, 21)]
LOG_LEVELS = ["DEBUG", "INFO", "WARN", "ERROR", "FATAL"]
LOG_LEVEL_WEIGHTS = [10, 50, 20, 15, 5]

MESSAGES = {
    "DEBUG": ["Cache hit for key=user:{}", "DB query took {}ms", "Retry attempt {}/3"],
    "INFO": ["Request processed in {}ms", "User u{} logged in", "Order ORD-{} created", "Health check passed"],
    "WARN": ["High memory usage: {}%", "Slow query detected: {}ms", "Rate limit approaching for client u{}"],
    "ERROR": ["Connection refused to downstream", "Timeout after {}ms", "Auth failed for user u{}", "DB deadlock"],
    "FATAL": ["Out of memory - shutting down", "Unrecoverable state corruption", "TLS handshake failure"],
}


def make_log():
    level = random.choices(LOG_LEVELS, weights=LOG_LEVEL_WEIGHTS, k=1)[0]
    ts = datetime.now() - timedelta(seconds=random.randint(0, 86400 * 90))
    msg_template = random.choice(MESSAGES[level])
    try:
        msg = msg_template.format(random.randint(1, 9999))
    except IndexError:
        msg = msg_template

    return {
        "timestamp": ts.strftime("%Y-%m-%d %H:%M:%S"),
        "service_name": random.choice(SERVICES),
        "host": random.choice(HOSTS),
        "log_level": level,
        "message": msg,
    }


def main():
    parser = argparse.ArgumentParser(description="Produce synthetic logs to Kafka")
    parser.add_argument("--broker", default="localhost:9092", help="Kafka broker address")
    parser.add_argument("--topic", default="logs_topic", help="Kafka topic name")
    parser.add_argument("--rows", type=int, default=1_000_000, help="Total messages to send")
    parser.add_argument("--batch-size", type=int, default=5000, help="Messages per batch flush")
    args = parser.parse_args()

    producer = KafkaProducer(
        bootstrap_servers=args.broker,
        value_serializer=lambda v: json.dumps(v).encode("utf-8"),
        batch_size=32768,
        linger_ms=50,
        compression_type="gzip",
    )

    print(f"Producing {args.rows:,} messages to {args.topic} @ {args.broker} ...")
    start = time.time()
    sent = 0

    for i in range(args.rows):
        producer.send(args.topic, value=make_log())
        sent += 1
        if sent % args.batch_size == 0:
            producer.flush()
            elapsed = time.time() - start
            rate = sent / elapsed
            print(f"  {sent:>10,} sent  ({rate:,.0f} msg/sec)")

    producer.flush()
    producer.close()

    elapsed = time.time() - start
    print(f"Done. {sent:,} messages in {elapsed:.1f}s ({sent / elapsed:,.0f} msg/sec)")


if __name__ == "__main__":
    main()
