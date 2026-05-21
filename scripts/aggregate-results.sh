#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
RESULTS_DIR="${PROJECT_DIR}/results"
RAW_DIR="${RESULTS_DIR}/raw"

mkdir -p "${RESULTS_DIR}"

FRAMEWORKS=("vorte" "node" "go")
ENDPOINTS=("ping" "serialize" "compute" "io_sim")

parse_wrk_output() {
    local file="$1"
    if [ ! -f "${file}" ]; then
        echo 'null'
        return
    fi

    local rps latency_avg latency_p50 latency_p90 latency_p99 total_requests socket_errors
    rps=$(grep -oP 'Requests/sec:\s+\K[\d.]+' "${file}" 2>/dev/null || echo "0")
    total_requests=$(grep -oP '(\d+)\s+requests in' "${file}" 2>/dev/null | grep -oP '\d+' || echo "0")

    local latency_line
    latency_line=$(grep -oP 'Latency\s+\K[\d.]+[mu]?s' "${file}" 2>/dev/null || echo "0us")
    latency_avg=$(echo "${latency_line}" | sed 's/us//;s/ms/*1000/' | bc 2>/dev/null || echo "0")

    latency_p50=$(grep -oP '50%\s+\K[\d.]+[mu]?s' "${file}" 2>/dev/null | sed 's/us//;s/ms/*1000/' | bc 2>/dev/null || echo "0")
    latency_p90=$(grep -oP '90%\s+\K[\d.]+[mu]?s' "${file}" 2>/dev/null | sed 's/us//;s/ms/*1000/' | bc 2>/dev/null || echo "0")
    latency_p99=$(grep -oP '99%\s+\K[\d.]+[mu]?s' "${file}" 2>/dev/null | sed 's/us//;s/ms/*1000/' | bc 2>/dev/null || echo "0")

    socket_errors=$(grep -oP 'Socket errors: connect \K\d+' "${file}" 2>/dev/null || echo "0")
    if [ "${socket_errors}" = "0" ]; then
        socket_errors=$(grep -oP 'Socket errors:.*?(\d+)' "${file}" 2>/dev/null | tail -1 | grep -oP '\d+' || echo "0")
    fi

    echo "{\"rps\": ${rps}, \"total_requests\": ${total_requests}, \"latency_avg_us\": ${latency_avg}, \"latency_p50_us\": ${latency_p50}, \"latency_p90_us\": ${latency_p90}, \"latency_p99_us\": ${latency_p99}, \"socket_errors\": ${socket_errors}}"
}

parse_resource_monitor() {
    local file="$1"
    if [ ! -f "${file}" ] || [ ! -s "${file}" ]; then
        echo '{"cpu_peak":"N/A","mem_peak":"N/A","cpu_avg":"N/A","mem_avg":"N/A"}'
        return
    fi

    local cpu_peak="0" mem_peak="0"
    local cpu_sum="0" mem_sum="0" count="0"

    while IFS='|' read -r cpu_str mem_str mem_pct_str; do
        local cpu_val mem_val
        cpu_val=$(echo "${cpu_str}" | sed 's/%//' | bc 2>/dev/null || echo "0")
        mem_val=$(echo "${mem_str}" | sed 's/[[:alpha:]]//g' | bc 2>/dev/null || echo "0")

        if [ "$(echo "${cpu_val} > ${cpu_peak}" | bc 2>/dev/null)" = "1" ]; then
            cpu_peak="${cpu_val}"
        fi
        if [ "$(echo "${mem_val} > ${mem_peak}" | bc 2>/dev/null)" = "1" ]; then
            mem_peak="${mem_val}"
        fi

        cpu_sum=$(echo "${cpu_sum} + ${cpu_val}" | bc 2>/dev/null || echo "0")
        mem_sum=$(echo "${mem_sum} + ${mem_val}" | bc 2>/dev/null || echo "0")
        count=$((count + 1))
    done < "${file}"

    local cpu_avg="0" mem_avg="0"
    if [ "${count}" -gt 0 ]; then
        cpu_avg=$(echo "scale=1; ${cpu_sum} / ${count}" | bc 2>/dev/null || echo "0")
        mem_avg=$(echo "scale=1; ${mem_sum} / ${count}" | bc 2>/dev/null || echo "0")
    fi

    echo "{\"cpu_peak\": \"${cpu_peak}%\", \"mem_peak_mb\": \"${mem_peak}\", \"cpu_avg\": \"${cpu_avg}%\", \"mem_avg_mb\": \"${mem_avg}\"}"
}

echo "Aggregating benchmark results..."

JSON_RESULT='{"timestamp":"'$(date -u +%Y-%m-%dT%H:%M:%SZ)'","frameworks":{}}'

for fw in "${FRAMEWORKS[@]}"; do
    echo "  Processing ${fw}..."

    FW_JSON='{"endpoints":{},"resources":{},"idle_rss":""}'

    for ep in "${ENDPOINTS[@]}"; do
        local raw_file="${RAW_DIR}/${fw}_${ep}.txt"
        if [ -f "${raw_file}" ]; then
            ep_data=$(parse_wrk_output "${raw_file}")
        else
            ep_data='{"rps":0,"total_requests":0,"latency_avg_us":0,"latency_p50_us":0,"latency_p90_us":0,"latency_p99_us":0,"socket_errors":0}'
        fi
        FW_JSON=$(echo "${FW_JSON}" | python3 -c "
import sys, json
d = json.load(sys.stdin)
d['endpoints']['${ep}'] = json.loads('${ep_data}')
print(json.dumps(d))
" 2>/dev/null || echo "${FW_JSON}")
    done

    local resource_file="${RAW_DIR}/${fw}_resource.tsv"
    resource_data=$(parse_resource_monitor "${resource_file}")
    FW_JSON=$(echo "${FW_JSON}" | python3 -c "
import sys, json
d = json.load(sys.stdin)
d['resources'] = json.loads('${resource_data}')
print(json.dumps(d))
" 2>/dev/null || echo "${FW_JSON}")

    local idle_rss_file="${RAW_DIR}/${fw}_idle_rss.txt"
    if [ -f "${idle_rss_file}" ]; then
        idle_rss=$(cat "${idle_rss_file}" | tr -d '[:space:]')
        FW_JSON=$(echo "${FW_JSON}" | python3 -c "
import sys, json
d = json.load(sys.stdin)
d['idle_rss'] = '${idle_rss}'
print(json.dumps(d))
" 2>/dev/null || echo "${FW_JSON}")
    fi

    JSON_RESULT=$(echo "${JSON_RESULT}" | python3 -c "
import sys, json
d = json.load(sys.stdin)
d['frameworks']['${fw}'] = json.loads('${FW_JSON}')
print(json.dumps(d))
" 2>/dev/null || echo "${JSON_RESULT}")
done

echo "${JSON_RESULT}" | python3 -m json.tool > "${RESULTS_DIR}/results.json" 2>/dev/null || echo "${JSON_RESULT}" > "${RESULTS_DIR}/results.json"
echo "JSON results saved to ${RESULTS_DIR}/results.json"

python3 "${SCRIPT_DIR}/generate-markdown.py" "${RESULTS_DIR}/results.json" "${RESULTS_DIR}/SUMMARY.md" 2>/dev/null || {
    echo "[Fallback markdown generation]"
    generate_fallback_markdown
}

echo "Markdown summary saved to ${RESULTS_DIR}/SUMMARY.md"

generate_fallback_markdown() {
    cat > "${RESULTS_DIR}/SUMMARY.md" << 'MDEOF'
# Benchmark Results

> Auto-generated summary. See `results.json` for full data.

## Raw Files

| File | Description |
|------|-------------|
| `raw/vorte_ping.txt` | Vorte /ping wrk output |
| `raw/vorte_serialize.txt` | Vorte /serialize wrk output |
| `raw/vorte_compute.txt` | Vorte /compute wrk output |
| `raw/vorte_io_sim.txt` | Vorte /io-sim wrk output |
| `raw/node_ping.txt` | Node.js /ping wrk output |
| `raw/node_serialize.txt` | Node.js /serialize wrk output |
| `raw/node_compute.txt` | Node.js /compute wrk output |
| `raw/node_io_sim.txt` | Node.js /io-sim wrk output |
| `raw/go_ping.txt` | Go /ping wrk output |
| `raw/go_serialize.txt` | Go /serialize wrk output |
| `raw/go_compute.txt` | Go /compute wrk output |
| `raw/go_io_sim.txt` | Go /io-sim wrk output |

MDEOF
}
