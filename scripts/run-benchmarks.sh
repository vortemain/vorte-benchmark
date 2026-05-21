#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
RESULTS_DIR="${PROJECT_DIR}/results"
RAW_DIR="${RESULTS_DIR}/raw"

source "${SCRIPT_DIR}/benchmark.config.sh"

mkdir -p "${RAW_DIR}"

log()  { echo "[$(date '+%H:%M:%S')] $*"; }
fail() { log "FATAL: $*"; exit 1; }

drop_caches() {
    if [ "$(id -u)" -eq 0 ]; then
        sync
        echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
    fi
}

container_ip() {
    local name="$1"
    docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "${name}" 2>/dev/null || echo ""
}

wait_for_endpoint() {
    local url="$1"
    local max_wait="${2:-30}"
    local elapsed=0
    while [ $elapsed -lt $max_wait ]; do
        if curl -sf -o /dev/null "${url}" 2>/dev/null; then
            return 0
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    return 1
}

measure_idle_rss() {
    local container_name="$1"
    local pid
    pid=$(docker inspect -f '{{.State.Pid}}' "${container_name}" 2>/dev/null || echo "0")
    if [ "$pid" -gt 0 ] && [ -f "/proc/${pid}/stat" ]; then
        local rss_pages
        rss_pages=$(awk '{print $24}' "/proc/${pid}/stat" 2>/dev/null || echo "0")
        echo $((rss_pages * 4))
    else
        docker stats --no-stream --format "{{.MemUsage}}" "${container_name}" 2>/dev/null | awk '{print $1}' || echo "0MB"
    fi
}

start_resource_monitor() {
    local container_name="$1"
    local output_file="$2"
    > "${output_file}"
    (
        while true; do
            docker stats --no-stream --format "{{.CPUPerc}}|{{.MemUsage}}|{{.MemPerc}}" "${container_name}" 2>/dev/null >> "${output_file}" || true
            sleep 1
        done
    ) &
    RESOURCE_MONITOR_PID=$!
}

stop_resource_monitor() {
    if [ -n "${RESOURCE_MONITOR_PID:-}" ]; then
        kill "${RESOURCE_MONITOR_PID}" 2>/dev/null || true
        wait "${RESOURCE_MONITOR_PID}" 2>/dev/null || true
        RESOURCE_MONITOR_PID=""
    fi
}

run_wrk_test() {
    local url="$1"
    local label="$2"
    local framework="$3"
    local endpoint="$4"
    local output_file="${RAW_DIR}/${framework}_${endpoint}.txt"

    log "  Warming up ${label} (${WRK_WARMUP_DURATION}s)..."
    wrk -t${WRK_THREADS} -c${WRK_CONNECTIONS} -d${WRK_WARMUP_DURATION}s "${url}" > /dev/null 2>&1 || true

    log "  Running load test ${label} (${WRK_TEST_DURATION}s, ${WRK_THREADS} threads, ${WRK_CONNECTIONS} connections)..."
    wrk -t${WRK_THREADS} -c${WRK_CONNECTIONS} -d${WRK_TEST_DURATION}s \
        --latency "${url}" > "${output_file}" 2>&1

    log "  Raw results saved to ${output_file}"
}

kill_framework() {
    local container_name="$1"
    log "  Stopping ${container_name}..."
    docker kill "${container_name}" 2>/dev/null || true
    docker rm -f "${container_name}" 2>/dev/null || true
    stop_resource_monitor
    sleep 2
}

run_post_test() {
    local url="$1"
    local label="$2"
    local framework="$3"
    local output_file="${RAW_DIR}/${framework}_serialize.txt"

    local payload='{"items":[{"id":'$(seq -s '},{"id":' 1 100)'}],"total":100}'
    payload='{"items":['
    for i in $(seq 1 100); do
        [ $i -gt 1 ] && payload+=","
        payload+="{\"id\":$i,\"name\":\"item_$i\",\"value\":0.$(shuf -i 10000-99999 -n1),\"tags\":[\"tag_1\",\"tag_2\",\"tag_3\",\"tag_4\",\"tag_5\"],\"metadata\":{\"created\":\"2025-01-01\",\"updated\":\"2025-06-01\",\"source\":\"benchmark\"}}"
    done
    payload+='],"total":100,"page":1,"per_page":100}'

    local tmp_body="/tmp/bench_serialize_payload.json"
    echo -n "${payload}" > "${tmp_body}"

    log "  Warming up ${label} (${WRK_WARMUP_DURATION}s)..."
    wrk -t${WRK_THREADS} -c${WRK_CONNECTIONS} -d${WRK_WARMUP_DURATION}s \
        -s "${SCRIPT_DIR}/wrk-post.lua" "${url}" > /dev/null 2>&1 || true

    log "  Running POST load test ${label}..."
    wrk -t${WRK_THREADS} -c${WRK_CONNECTIONS} -d${WRK_TEST_DURATION}s \
        -s "${SCRIPT_DIR}/wrk-post.lua" --latency "${url}" > "${output_file}" 2>&1

    rm -f "${tmp_body}"
    log "  Raw POST results saved to ${output_file}"
}

# ── Framework runners ────────────────────────────────────────────────

run_vorte() {
    local container_name="bench_vorte"
    local port=8000
    local base_url="http://127.0.0.1:${port}"

    log "Ensuring vorte-framework source is available..."
    if [ ! -d "${VORTE_FRAMEWORK_PATH}" ]; then
        log "  Cloning vorte-framework from git@github.com:vortemain/vorte-framework.git ..."
        git clone --depth 1 git@github.com:vortemain/vorte-framework.git "${VORTE_FRAMEWORK_PATH}"
    fi

    log "Building Vorte container..."
    docker build -t benchmark-vorte \
        -f "${PROJECT_DIR}/frameworks/vorte/Dockerfile" \
        "${PROJECT_DIR}" 2>&1 | tail -5

    log "Starting Vorte container (port ${port}, cpus ${CPU_LIMIT_VORTE}, mem ${MEM_LIMIT_VORTE})..."
    docker run -d \
        --name "${container_name}" \
        --cpus="${CPU_LIMIT_VORTE}" \
        --memory="${MEM_LIMIT_VORTE}" \
        --network=host \
        benchmark-vorte

    if ! wait_for_endpoint "${base_url}/ping" 60; then
        log "Vorte failed to start!"
        docker logs "${container_name}" 2>&1 | tail -30
        kill_framework "${container_name}"
        return 1
    fi

    local idle_rss
    idle_rss=$(measure_idle_rss "${container_name}")
    log "  Idle RSS: ${idle_rss} KB"
    echo "${idle_rss}" > "${RAW_DIR}/vorte_idle_rss.txt"

    local monitor_file="${RAW_DIR}/vorte_resource.tsv"
    start_resource_monitor "${container_name}" "${monitor_file}"

    run_wrk_test "${base_url}/ping"    "Vorte /ping"    "vorte" "ping"
    run_post_test "${base_url}/serialize" "Vorte /serialize" "vorte"
    run_wrk_test "${base_url}/compute" "Vorte /compute" "vorte" "compute"
    run_wrk_test "${base_url}/io-sim"  "Vorte /io-sim"  "vorte" "io_sim"

    stop_resource_monitor
    kill_framework "${container_name}"
    drop_caches
}

run_node() {
    local container_name="bench_node"
    local port=8001
    local base_url="http://127.0.0.1:${port}"

    log "Building Node.js container..."
    docker build -t benchmark-node \
        -f "${PROJECT_DIR}/frameworks/node/Dockerfile" \
        "${PROJECT_DIR}/frameworks/node" 2>&1 | tail -5

    log "Starting Node.js container (port ${port}, cpus ${CPU_LIMIT_NODE}, mem ${MEM_LIMIT_NODE})..."
    docker run -d \
        --name "${container_name}" \
        --cpus="${CPU_LIMIT_NODE}" \
        --memory="${MEM_LIMIT_NODE}" \
        --network=host \
        benchmark-node

    if ! wait_for_endpoint "${base_url}/ping" 30; then
        log "Node.js failed to start!"
        docker logs "${container_name}" 2>&1 | tail -30
        kill_framework "${container_name}"
        return 1
    fi

    local idle_rss
    idle_rss=$(measure_idle_rss "${container_name}")
    log "  Idle RSS: ${idle_rss} KB"
    echo "${idle_rss}" > "${RAW_DIR}/node_idle_rss.txt"

    local monitor_file="${RAW_DIR}/node_resource.tsv"
    start_resource_monitor "${container_name}" "${monitor_file}"

    run_wrk_test "${base_url}/ping"    "Node.js /ping"    "node" "ping"
    run_post_test "${base_url}/serialize" "Node.js /serialize" "node"
    run_wrk_test "${base_url}/compute" "Node.js /compute" "node" "compute"
    run_wrk_test "${base_url}/io-sim"  "Node.js /io-sim"  "node" "io_sim"

    stop_resource_monitor
    kill_framework "${container_name}"
    drop_caches
}

run_go() {
    local container_name="bench_go"
    local port=8002
    local base_url="http://127.0.0.1:${port}"

    log "Building Go container..."
    docker build -t benchmark-go \
        -f "${PROJECT_DIR}/frameworks/go/Dockerfile" \
        "${PROJECT_DIR}/frameworks/go" 2>&1 | tail -5

    log "Starting Go container (port ${port}, cpus ${CPU_LIMIT_GO}, mem ${MEM_LIMIT_GO})..."
    docker run -d \
        --name "${container_name}" \
        --cpus="${CPU_LIMIT_GO}" \
        --memory="${MEM_LIMIT_GO}" \
        --network=host \
        benchmark-go

    if ! wait_for_endpoint "${base_url}/ping" 30; then
        log "Go failed to start!"
        docker logs "${container_name}" 2>&1 | tail -30
        kill_framework "${container_name}"
        return 1
    fi

    local idle_rss
    idle_rss=$(measure_idle_rss "${container_name}")
    log "  Idle RSS: ${idle_rss} KB"
    echo "${idle_rss}" > "${RAW_DIR}/go_idle_rss.txt"

    local monitor_file="${RAW_DIR}/go_resource.tsv"
    start_resource_monitor "${container_name}" "${monitor_file}"

    run_wrk_test "${base_url}/ping"    "Go /ping"    "go" "ping"
    run_post_test "${base_url}/serialize" "Go /serialize" "go"
    run_wrk_test "${base_url}/compute" "Go /compute" "go" "compute"
    run_wrk_test "${base_url}/io-sim"  "Go /io-sim"  "go" "io_sim"

    stop_resource_monitor
    kill_framework "${container_name}"
    drop_caches
}

# ── Main ─────────────────────────────────────────────────────────────

log "============================================"
log "  Vorte Benchmark Suite"
log "  $(date)"
log "============================================"

log "System info:"
uname -a
grep -c ^processor /proc/cpuinfo 2>/dev/null || echo "N/A"
free -h 2>/dev/null || echo "N/A"

log "Checking dependencies..."
command -v wrk >/dev/null 2>&1 || fail "wrk not found. Install: https://github.com/wg/wrk"
command -v docker >/dev/null 2>&1 || fail "docker not found"
docker info >/dev/null 2>&1 || fail "docker daemon not running"

log "Cleaning up any leftover containers..."
docker kill bench_vorte bench_node bench_go 2>/dev/null || true
docker rm -f bench_vorte bench_node bench_go 2>/dev/null || true
drop_caches

log ""
log "── Phase 1: Vorte Framework ──"
run_vorte

log ""
log "── Phase 2: Node.js ──"
run_node

log ""
log "── Phase 3: Go ──"
run_go

log ""
log "── Aggregating results ──"
bash "${SCRIPT_DIR}/aggregate-results.sh"

log ""
log "============================================"
log "  Benchmark complete!"
log "  Results in: ${RESULTS_DIR}/"
log "============================================"
