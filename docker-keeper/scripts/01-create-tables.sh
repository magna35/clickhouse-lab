#!/bin/bash
# create tables: replicated + kafka engine + MV
set -euo pipefail

echo "checking keeper znodes:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT * FROM system.zookeeper WHERE path = '/' FORMAT PrettyCompact
"

echo ""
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

echo "creating kafka engine table..."
docker exec clickhouse-01 clickhouse-client --query "
CREATE TABLE IF NOT EXISTS logs_kafka ON CLUSTER 'ch_cluster'
(
    timestamp DateTime,
    service_name String,
    host String,
    log_level String,
    message String
)
ENGINE = Kafka()
SETTINGS
    kafka_broker_list = 'kafka:29092',
    kafka_topic_list = 'logs_topic',
    kafka_group_name = 'ch_logs_consumer',
    kafka_format = 'JSONEachRow',
    kafka_num_consumers = 1;
"

echo "creating materialized view (kafka -> logs)..."
docker exec clickhouse-01 clickhouse-client --query "
CREATE MATERIALIZED VIEW IF NOT EXISTS logs_kafka_mv ON CLUSTER 'ch_cluster'
TO logs AS
SELECT
    timestamp,
    service_name,
    host,
    log_level,
    message
FROM logs_kafka;
"

echo ""
echo "tables on each node:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    echo "-- $node --"
    docker exec $node clickhouse-client --query "SHOW TABLES"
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

echo "keeper znodes:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT name, path FROM system.zookeeper WHERE path = '/clickhouse' FORMAT PrettyCompact
"
