#!/bin/bash
# failover + recovery test
set -euo pipefail

echo "-- failover test --"

echo "baseline counts:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    count=$(docker exec $node clickhouse-client --query "SELECT count() FROM logs")
    echo "  $node: $count rows"
done

echo ""
echo "stopping clickhouse-03..."
docker stop clickhouse-03

echo "inserting 50k rows while node is down..."
docker exec clickhouse-01 clickhouse-client --query "
INSERT INTO logs
SELECT
    now() - toIntervalSecond(rand() % 3600),
    arrayElement(['auth-svc','api-gw','order-svc','payment-svc'], (rand() % 4) + 1),
    concat('failover-host-', toString(rand() % 3)),
    arrayElement(['ERROR','WARN','INFO'], (rand() % 3) + 1),
    concat('Failover test log entry #', toString(number))
FROM numbers(50000)
"

echo "counts with clickhouse-03 down:"
for node in clickhouse-01 clickhouse-02; do
    count=$(docker exec $node clickhouse-client --query "SELECT count() FROM logs")
    echo "  $node: $count rows"
done
echo "  clickhouse-03: OFFLINE"

echo ""
echo "bringing clickhouse-03 back..."
docker start clickhouse-03
echo "waiting 15s for sync..."
sleep 15

echo "post-recovery counts:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    count=$(docker exec $node clickhouse-client --query "SELECT count() FROM logs")
    echo "  $node: $count rows"
done

echo ""
echo "replication queue on clickhouse-03:"
docker exec clickhouse-03 clickhouse-client --query "
SELECT
    database, table, replica_name, type, source_replica, new_part_name, is_currently_executing
FROM system.replication_queue
WHERE table = 'logs'
FORMAT PrettyCompact
"

echo "replica status:"
for node in clickhouse-01 clickhouse-02 clickhouse-03; do
    echo "-- $node --"
    docker exec $node clickhouse-client --query "
    SELECT
        replica_name, is_leader, is_readonly,
        absolute_delay, queue_size, active_replicas
    FROM system.replicas
    WHERE table = 'logs'
    FORMAT PrettyCompact
    "
done

echo ""
echo "mutations:"
docker exec clickhouse-01 clickhouse-client --query "
SELECT
    database, table, mutation_id, command, is_done, parts_to_do
FROM system.mutations
WHERE table = 'logs'
FORMAT PrettyCompact
"

echo "done."
