# ClickHouse Replicated Cluster Lab

This repo contains two working ClickHouse cluster setups that I built to evaluate replication, failover, query performance, and monitoring. 

Both Docker setups were fully tested end-to-end with logs captured for each part.

## What's in here

```
docker/                  -- ZooKeeper-based 3-node cluster
docker-keeper/           -- Keeper + Kafka + Prometheus/Grafana setup
queries/                 -- SQL files for the performance analysis
scripts/                 -- shared Python ingestion script
```

## Setup 1: Docker + ZooKeeper

Straightforward 3-node replicated cluster with ZooKeeper for coordination. Single shard, 3 replicas. Also runs Prometheus + Grafana for monitoring.

```bash
cd docker/
docker-compose up -d
bash scripts/01-create-table.sh
bash scripts/03-ingest-data.sh 1000000
bash scripts/05-run-queries.sh
bash scripts/04-failover-test.sh
bash scripts/06-bonus-monitoring.sh
```

Logs from the run are in `docker/logs/`. The cluster ended up with 1,050,000 rows across all replicas (1M from initial ingestion + 50K inserted during the failover test). After bringing the killed node back, replication queue drained fully -- zero delay, all 3 replicas in sync.

### Things I ran into

- ZooKeeper 3.8 ships with `ruok` disabled by default. Had to set `ZOO_4LW_COMMANDS_WHITELIST` to get the healthcheck working.
- ClickHouse 24.3 in Docker binds to `127.0.0.1` by default, which means the interserver HTTP port (9009) wasn't reachable between containers. Fixed by adding `listen_host: 0.0.0.0` in config.d.
- Port 9000 was already in use locally (SSH tunnel), so I remapped the native ports to 9100-9102.

## Setup 2: Docker + Keeper + Kafka

Replaced ZooKeeper with ClickHouse Keeper (native Raft-based coordination), added Kafka for streaming ingestion, and wired up Prometheus + Grafana with a pre-provisioned dashboard.

The ingestion pipeline: Python producer pushes JSON messages to Kafka, ClickHouse's Kafka engine table consumes them, and a Materialized View routes them into the replicated MergeTree table. All automatic.

```bash
cd docker-keeper/
docker-compose up -d
bash scripts/01-create-tables.sh
pip3 install kafka-python-ng
python3 scripts/02-kafka-producer.py       
bash scripts/03-verify-kafka-ingestion.sh
bash scripts/04-run-queries.sh
bash scripts/05-failover-test.sh
bash scripts/06-grafana-proof.sh
```

Logs in `docker-keeper/logs/`.

### Kafka pipeline details

The producer hit about 50K messages/sec. ClickHouse consumed them through a Kafka engine table with `JSONEachRow` format, and the MV pushed them to the replicated `logs` table. All 1M rows showed up on all 3 replicas within a few seconds.

```sql
CREATE TABLE logs_kafka ON CLUSTER 'ch_cluster' (...)
ENGINE = Kafka()
SETTINGS
    kafka_broker_list = 'kafka:29092',
    kafka_topic_list = 'logs_topic',
    kafka_group_name = 'ch_logs_consumer',
    kafka_format = 'JSONEachRow';

CREATE MATERIALIZED VIEW logs_kafka_mv ON CLUSTER 'ch_cluster'
TO logs AS SELECT * FROM logs_kafka;
```

Dual Kafka listeners were needed -- `INTERNAL://kafka:29092` for ClickHouse (inside Docker network) and `EXTERNAL://localhost:9092` for the Python producer running on the host.

### Keeper vs ZooKeeper

Keeper worked well. The config is simpler -- just a single XML file vs dealing with ZK's Java settings. the `four_letter_word_white_list` setting needs to go at the `keeper_server` level, not inside `coordination_settings` (found that out from a crash log). Keeper's `mntr` output confirmed it was handling all the coordination:

```
zk_version      v24.3.18.7-stable
zk_znode_count  167
zk_num_alive_connections  3
```

### Grafana proof

Prometheus scrapes all 3 CH nodes on port 9363. Verified via the Prometheus API that targets were UP and metrics were flowing:

- Memory tracking: ~260-330 MiB per node
- Insert rate showing up after ingestion
- Replication delay at 0s across all nodes


## Schema design

```sql
CREATE TABLE logs ON CLUSTER '{cluster}'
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
```

Monthly partitioning keeps partition count reasonable for ~90 days of data while still allowing partition pruning on time-based queries. The primary key `(service_name, timestamp)` matches the most common access pattern -- filter by service first, then scan a time range.

## Query analysis (Part 3)

Ran four query types against the 1M row dataset:

1. Error counts per service -- simple GROUP BY, fast since it only touches `log_level` and `service_name` columns
2. Traffic per host -- used `countIf()` for conditional aggregates (errors, warnings) in a single pass
3. Hourly histogram -- `toStartOfHour()` grouping, with a `WHERE timestamp >= now() - INTERVAL 7 DAY` to hit only relevant partitions
4. Service error rate trends -- daily breakdown with percentage calculation

For the slow query simulation, I ran a `SELECT ... ORDER BY message, timestamp LIMIT 100` without any partition filter. This forced a full scan across all partitions and a sort on `message` which isn't in the primary key. The `EXPLAIN` output confirmed it was doing a full `ReadFromMergeTree` followed by sorting.

The fix: add `PREWHERE log_level = 'ERROR'` for early filtering (reads less data from disk) and `WHERE timestamp >= now() - INTERVAL 7 DAY` for partition pruning. Could also add a `tokenbf_v1` index on `message` for text searches.

## Failover test (Part 4)

Same procedure for both setups:

1. Confirmed baseline: 1M rows on all 3 replicas
2. Killed clickhouse-03 (`docker stop`)
3. Inserted 50K rows to clickhouse-01 while node-03 was down
4. Verified clickhouse-01 and clickhouse-02 both had 1,050,000 rows
5. Brought clickhouse-03 back (`docker start`)
6. Waited ~15 seconds, checked counts -- all 3 nodes at 1,050,000
7. `system.replication_queue` was empty, `absolute_delay = 0`, `active_replicas = 3`

The recovery was automatic -- no manual intervention needed. ClickHouse fetched the missing parts from the other replicas as soon as the node came back.

## Decisions and tradeoffs

| Choice | Why |
|--------|-----|
| Single shard / 3 replicas for Docker setups | Wanted to focus on replication behavior, not distributed queries. Simpler to reason about during failover tests. |
| Keeper over ZooKeeper | It's a native CH component, one less thing to manage. Uses the same ZK protocol so CH doesn't care which one is behind it. |
| Kafka KRaft mode | Apache Kafka's own image, no ZK dependency for Kafka either. Simpler stack overall. |
| `internal_replication = true` | Lets CH handle which replica gets the data and replicates it, rather than the client writing to all replicas. |
| Monthly partitions | Daily would create too many parts for 90 days of data. Monthly gives 3-4 partitions which is manageable. |



