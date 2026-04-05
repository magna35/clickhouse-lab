#!/bin/bash
# check that metrics are flowing into grafana via prometheus
set -euo pipefail

echo "-- monitoring check --"

echo "prometheus targets:"
curl -s "http://localhost:9090/api/v1/targets" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for t in data.get('data', {}).get('activeTargets', []):
    print(f\"  {t['labels'].get('instance','?'):30s} health={t['health']:6s} lastScrape={t.get('lastScrape','?')}\")
"

echo ""
echo "memory tracking (per node):"
curl -s "http://localhost:9090/api/v1/query?query=ClickHouseMetrics_MemoryTracking" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for r in data['data']['result']:
    inst = r['metric'].get('instance','?')
    val = int(float(r['value'][1]))
    print(f'  {inst:30s} {val / 1048576:.1f} MiB')
"

echo ""
echo "insert rate (5m avg):"
curl -s "http://localhost:9090/api/v1/query?query=rate(ClickHouseProfileEvents_InsertedRows[5m])" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for r in data['data']['result']:
    inst = r['metric'].get('instance','?')
    val = float(r['value'][1])
    print(f'  {inst:30s} {val:.1f} rows/sec')
"

echo ""
echo "active parts:"
curl -s "http://localhost:9090/api/v1/query?query=ClickHouseMetrics_PartsActive" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for r in data['data']['result']:
    inst = r['metric'].get('instance','?')
    val = r['value'][1]
    print(f'  {inst:30s} {val} parts')
"

echo ""
echo "qps (1m rate):"
curl -s "http://localhost:9090/api/v1/query?query=rate(ClickHouseProfileEvents_Query[1m])" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for r in data['data']['result']:
    inst = r['metric'].get('instance','?')
    val = float(r['value'][1])
    print(f'  {inst:30s} {val:.2f} qps')
"

echo ""
echo "replication delay:"
curl -s "http://localhost:9090/api/v1/query?query=ClickHouseAsyncMetrics_ReplicasMaxAbsoluteDelay" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for r in data['data']['result']:
    inst = r['metric'].get('instance','?')
    val = float(r['value'][1])
    print(f'  {inst:30s} {val:.1f}s delay')
"

echo ""
echo "grafana:"
curl -s "http://localhost:3000/api/health" | python3 -m json.tool

curl -s -u admin:admin "http://localhost:3000/api/dashboards/uid/clickhouse-overview" | python3 -c "
import sys, json
data = json.load(sys.stdin)
dash = data.get('dashboard', {})
print(f\"  Title:  {dash.get('title', 'N/A')}\")
print(f\"  UID:    {dash.get('uid', 'N/A')}\")
print(f\"  Panels: {len(dash.get('panels', []))}\")
"

echo ""
echo "keeper 4lw stats:"
docker exec clickhouse-keeper bash -c "echo mntr | nc localhost 9181" 2>/dev/null || \
docker exec clickhouse-keeper sh -c "echo mntr | nc localhost 9181" 2>/dev/null || \
echo "  (4lw not available)"

echo ""
echo "urls:"
echo "  prometheus:  http://localhost:9090"
echo "  grafana:     http://localhost:3000  (admin/admin)"
echo "  dashboard:   http://localhost:3000/d/clickhouse-overview"
