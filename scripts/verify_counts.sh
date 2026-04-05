#!/bin/bash
# check row counts across replicas
set -euo pipefail

echo "row counts:"
for port in 9000 9001 9002; do
    count=$(clickhouse-client --host 127.0.0.1 --port $port --query "SELECT count() FROM logs")
    echo "  port $port: $count rows"
done

echo ""
echo "by partition:"
clickhouse-client --host 127.0.0.1 --port 9000 --query "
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
