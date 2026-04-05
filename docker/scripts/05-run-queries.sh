#!/bin/bash
# query performance + troubleshooting
set -euo pipefail

echo "-- query tests --"

echo "error counts per service (30d):"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    service_name,
    count() AS error_count
FROM logs
WHERE log_level = 'ERROR'
  AND timestamp >= now() - INTERVAL 30 DAY
GROUP BY service_name
ORDER BY error_count DESC
FORMAT PrettyCompact
"

echo ""
echo "traffic per host:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    host,
    count() AS total_logs,
    countIf(log_level = 'ERROR') AS errors,
    countIf(log_level = 'WARN') AS warnings
FROM logs
GROUP BY host
ORDER BY total_logs DESC
FORMAT PrettyCompact
"

echo ""
echo "hourly histogram (7d):"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    toStartOfHour(timestamp) AS hour,
    count() AS log_count,
    countIf(log_level = 'ERROR') AS errors,
    countIf(log_level = 'WARN') AS warnings
FROM logs
WHERE timestamp >= now() - INTERVAL 7 DAY
GROUP BY hour
ORDER BY hour
FORMAT PrettyCompact
"

echo ""
echo "error rate by day+service (top 50):"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    toDate(timestamp) AS day,
    service_name,
    count() AS total,
    countIf(log_level IN ('ERROR', 'FATAL')) AS errors,
    round(errors / total * 100, 2) AS error_rate_pct
FROM logs
GROUP BY day, service_name
ORDER BY day DESC, error_rate_pct DESC
LIMIT 50
FORMAT PrettyCompact
"

echo ""
echo "running slow query (full scan, ORDER BY message)..."
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    service_name, host, log_level, message, timestamp
FROM logs
ORDER BY message, timestamp
LIMIT 100
FORMAT Null
"

echo "explain plan:"
docker exec clickhouse-01 clickhouse-client --query "
EXPLAIN PLAN
SELECT
    service_name, host, log_level, message, timestamp
FROM logs
ORDER BY message, timestamp
LIMIT 100
"

echo ""
echo "slowest queries from query_log:"
docker exec clickhouse-01 clickhouse-client --query "
SYSTEM FLUSH LOGS
"
sleep 1
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    query_id,
    type,
    query_duration_ms,
    read_rows,
    formatReadableSize(read_bytes) AS read_size,
    result_rows,
    formatReadableSize(memory_usage) AS mem_usage,
    substring(query, 1, 120) AS query_preview
FROM system.query_log
WHERE type = 'QueryFinish'
  AND query_duration_ms > 100
  AND query NOT LIKE '%system.query_log%'
ORDER BY query_duration_ms DESC
LIMIT 10
FORMAT PrettyCompact
"

echo ""
echo "parts info:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    partition,
    count() AS parts,
    sum(rows) AS total_rows,
    formatReadableSize(sum(bytes_on_disk)) AS disk_size,
    formatReadableSize(sum(data_compressed_bytes)) AS compressed,
    formatReadableSize(sum(data_uncompressed_bytes)) AS uncompressed
FROM system.parts
WHERE table = 'logs' AND active
GROUP BY partition
ORDER BY partition
FORMAT PrettyCompact
"

echo "active merges:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    database, table, elapsed, progress, num_parts,
    result_part_name, formatReadableSize(total_size_bytes_compressed) AS size
FROM system.merges
WHERE table = 'logs'
FORMAT PrettyCompact
"

echo ""
echo "optimized query (PREWHERE + partition filter):"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    service_name, host, log_level, message, timestamp
FROM logs
PREWHERE log_level = 'ERROR'
WHERE timestamp >= now() - INTERVAL 7 DAY
ORDER BY timestamp DESC
LIMIT 100
FORMAT PrettyCompact
"

echo "done."
