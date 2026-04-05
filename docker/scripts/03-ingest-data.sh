#!/bin/bash
# ingest synthetic log data
set -euo pipefail

ROWS=${1:-1000000}

echo "inserting $ROWS rows into clickhouse-01..."

docker exec clickhouse-01 clickhouse-client --query "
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
    concat('Log entry #', toString(number), ' ts=', toString(now() - toIntervalSecond(rand() % 86400)), ' svc=', arrayElement(['auth','api','order','pay','user'], (rand() % 5) + 1))
FROM numbers($ROWS)
"

echo "done. waiting 5s for replication..."
sleep 5

echo "row counts:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    count=$(docker exec $node clickhouse-client --query "SELECT count() FROM logs")
    echo "  $node: $count rows"
done

echo ""
echo "parts:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    partition,
    sum(rows) AS total_rows,
    count() AS parts_count,
    formatReadableSize(sum(bytes_on_disk)) AS disk_size
FROM system.parts
WHERE table = 'logs' AND active
GROUP BY partition
ORDER BY partition
FORMAT PrettyCompact
"
