-- error counts per service (last 30 days)
SELECT
    service_name,
    count() AS error_count
FROM logs
WHERE log_level = 'ERROR'
  AND timestamp >= now() - INTERVAL 30 DAY
GROUP BY service_name
ORDER BY error_count DESC;

-- traffic per host
SELECT
    host,
    count() AS total_logs,
    countIf(log_level = 'ERROR') AS errors,
    countIf(log_level = 'WARN') AS warnings
FROM logs
GROUP BY host
ORDER BY total_logs DESC;

-- hourly histogram (last 7 days)
SELECT
    toStartOfHour(timestamp) AS hour,
    count() AS log_count,
    countIf(log_level = 'ERROR') AS errors,
    countIf(log_level = 'WARN') AS warnings
FROM logs
WHERE timestamp >= now() - INTERVAL 7 DAY
GROUP BY hour
ORDER BY hour;

-- error rate by day + service
SELECT
    toDate(timestamp) AS day,
    service_name,
    count() AS total,
    countIf(log_level IN ('ERROR', 'FATAL')) AS errors,
    round(errors / total * 100, 2) AS error_rate_pct
FROM logs
GROUP BY day, service_name
ORDER BY day DESC, error_rate_pct DESC
LIMIT 50;


-- full scan, no partition filter, ORDER BY non-indexed column
SELECT
    service_name,
    host,
    log_level,
    message,
    timestamp
FROM logs
ORDER BY message, timestamp
LIMIT 100;


-- check query_log for the slow ones
SELECT
    query_id,
    type,
    query_duration_ms,
    read_rows,
    read_bytes,
    result_rows,
    memory_usage,
    query
FROM system.query_log
WHERE type = 'QueryFinish'
  AND query_duration_ms > 1000
ORDER BY query_duration_ms DESC
LIMIT 10;


-- explain plan for the slow query
EXPLAIN PLAN
SELECT
    service_name, host, log_level, message, timestamp
FROM logs
ORDER BY message, timestamp
LIMIT 100;


-- parts layout
SELECT
    partition,
    name,
    rows,
    bytes_on_disk,
    data_compressed_bytes,
    data_uncompressed_bytes,
    marks_bytes
FROM system.parts
WHERE table = 'logs' AND active
ORDER BY partition;


-- check merges
SELECT
    database, table, elapsed, progress, num_parts,
    result_part_name, total_size_bytes_compressed
FROM system.merges
WHERE table = 'logs';


-- fixed version: PREWHERE for early filtering + partition pruning via WHERE on timestamp
SELECT
    service_name,
    host,
    log_level,
    message,
    timestamp
FROM logs
PREWHERE log_level = 'ERROR'
WHERE timestamp >= now() - INTERVAL 7 DAY
ORDER BY timestamp DESC
LIMIT 100;

-- could also add a bloom filter index on message if we need text search:
-- ALTER TABLE logs ADD INDEX idx_message message TYPE tokenbf_v1(10240, 3, 0) GRANULARITY 4;
-- ALTER TABLE logs MATERIALIZE INDEX idx_message;
