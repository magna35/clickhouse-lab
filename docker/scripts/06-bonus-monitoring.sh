#!/bin/bash
# check prometheus + grafana
set -euo pipefail

echo "-- monitoring check --"

echo "clickhouse http endpoints:"
for port in 8123 8124 8125; do
    host_port=$((port - 8123 + 1))
    node="clickhouse-0$host_port"
    status=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:$port/ping" 2>/dev/null || echo "DOWN")
    echo "  $node HTTP: $status"
done

echo ""
echo "sample metric (MemoryTracking):"
curl -s "http://localhost:9090/api/v1/query?query=ClickHouseMetrics_MemoryTracking" 2>/dev/null | python3 -m json.tool 2>/dev/null | head -30 || echo "  prometheus not ready yet"

echo ""
echo "prometheus targets:"
curl -s "http://localhost:9090/api/v1/targets" 2>/dev/null | python3 -c "
import sys, json
data = json.load(sys.stdin)
for t in data.get('data', {}).get('activeTargets', []):
    print(f\"  {t['labels'].get('instance','?'):30s} state={t['health']:6s} lastScrape={t.get('lastScrape','?')}\")
" 2>/dev/null || echo "  prometheus not ready yet"

echo ""
echo "grafana health:"
curl -s "http://localhost:3000/api/health" 2>/dev/null | python3 -m json.tool 2>/dev/null || echo "  grafana not ready yet"

echo ""
echo "urls:"
echo "  prometheus:  http://localhost:9090"
echo "  grafana:     http://localhost:3000  (admin/admin)"
echo "  dashboard:   http://localhost:3000/d/clickhouse-overview"
