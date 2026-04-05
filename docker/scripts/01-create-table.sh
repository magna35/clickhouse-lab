#!/bin/bash
# create replicated logs table
set -euo pipefail

echo "creating logs table on cluster..."

docker exec clickhouse-01 clickhouse-client --query "
CREATE TABLE IF NOT EXISTS logs ON CLUSTER 'ch_cluster'
(
    timestamp DateTime,
    service_name String,
    host String,
    log_level String,
    message String
)
ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/logs', '{replica}')
PARTITION BY toYYYYMM(timestamp)
ORDER BY (service_name, timestamp);
"

echo "verifying on all nodes:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    echo "-- $node --"
    docker exec $node clickhouse-client --query "SHOW CREATE TABLE logs"
done

echo ""
echo "replica status:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    database, table, replica_name, is_leader, is_readonly,
    absolute_delay, total_replicas, active_replicas
FROM system.replicas
WHERE table = 'logs'
FORMAT PrettyCompact
"
