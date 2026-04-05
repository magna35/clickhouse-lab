#!/bin/bash
# verify kafka -> clickhouse ingestion
set -euo pipefail

echo "row counts per replica:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    count=$(docker exec $node clickhouse-client --query "SELECT count() FROM logs")
    echo "  $node: $count rows"
done

echo ""
echo "latest 10 rows:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT timestamp, service_name, host, log_level, substring(message, 1, 60) AS msg
FROM logs
ORDER BY timestamp DESC
LIMIT 10
FORMAT PrettyCompact
"

echo ""
echo "kafka consumer status:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT * FROM system.kafka_consumers FORMAT PrettyCompact
" 2>/dev/null || echo "  (system.kafka_consumers not available in this version)"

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
