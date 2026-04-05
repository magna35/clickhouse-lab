#!/bin/bash
# check replication status
set -euo pipefail

echo "cluster status:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT * FROM system.clusters WHERE cluster = 'ch_cluster' FORMAT PrettyCompact
"

echo ""
echo "zookeeper znodes:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT name, value, path FROM system.zookeeper WHERE path = '/clickhouse/tables/01' FORMAT PrettyCompact
"

echo ""
echo "replica status per node:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    echo "-- $node --"
    docker exec $node clickhouse-client --query "
    SELECT
        database, table, replica_name, is_leader, is_readonly,
        absolute_delay, queue_size, total_replicas, active_replicas
    FROM system.replicas
    WHERE table = 'logs'
    FORMAT PrettyCompact
    "
done

echo ""
echo "parts distribution:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    echo "-- $node --"
    docker exec $node clickhouse-client --query "
    SELECT
        partition, name, rows, bytes_on_disk, active
    FROM system.parts
    WHERE table = 'logs' AND active
    FORMAT PrettyCompact
    "
done
