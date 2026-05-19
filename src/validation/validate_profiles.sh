#!/bin/bash

NGINX_PORT="-p 8080:80"
MEMCACHED_PORT_MAPPING="-p 11212:11211"
BIND9_PORT="-p 53:53/udp -p 53:53/tcp"
MEMCACHED_PORT=11212

# --- CONFIGURATION ---
PROFILE_DIR="/home/vboxuser/Desktop/syscall-thesis/syscall-results/refined_profiles"
LOG_DIR="./validation_logs"
mkdir -p "$LOG_DIR"

# Colors for output
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

WORKLOAD_LOG="${LOG_DIR}/workload.log"

# --- HELPER FUNCTIONS ---

# Check if container is actually running
check_container_health() {
    local container=$1
    local state=$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null)
    
    if [ "$state" != "true" ]; then
        echo -e "${RED}[FATAL] Container '$container' crashed!${NC}"
        echo -e "${YELLOW}--- Container Logs ---${NC}"
        docker logs "$container" | tail -n 5
        echo -e "${YELLOW}----------------------${NC}"
        return 1
    fi
    return 0
}

# --- APPLICATION WORKLOADS ---

run_nginx_workload() {
    local container=$1

    echo "[*] Phase 1: Basic HTTP correctness (GET, HEAD, range)..."

    curl -s -o /dev/null -w "%{http_code}" http://localhost:8080 || true
    curl -I http://localhost:8080 || true
    curl -r 0-1024 http://localhost:8080 || true   # triggers sendfile path variation

    echo "[*] Phase 2: Light Load (baseline epoll behavior)..."
    wrk -t1 -c10 -d5s http://localhost:8080/ 2>&1 | tee "$LOG_DIR/nginx_light.log"

    echo "[*] Phase 3: Medium Load (event loop stress)..."
    wrk -t2 -c50 -d10s http://localhost:8080/ 2>&1 | tee "$LOG_DIR/nginx_medium.log"

    echo "[*] Phase 4: Heavy Load (stress + socket churn)..."
    wrk -t4 -c200 -d15s http://localhost:8080/ 2>&1 | tee "$LOG_DIR/nginx_heavy.log"

    echo "[*] Phase 5: Connection churn test (accept4/socket stress)..."
    for i in {1..50}; do
        curl -s http://localhost:8080/ >/dev/null &
    done
    wait

    echo "[*] Phase 6: Slow request simulation (timing + epoll timeout)..."
    curl --limit-rate 10k http://localhost:8080/large-file.zip -o /dev/null || true

    echo "[*] Phase 7: Reload + signal path validation..."
    docker exec "$container" nginx -s reload || true

    syscall_diversity_phase
    syscall_pressure_phase
}

run_memcached_workload() {
    local container=$1
    local APP="memcached"

    echo "[*] Ensuring memcached health..."

    mkdir -p "$LOG_DIR"

    # -----------------------------
    # Phase 1
    # -----------------------------
    local LOG1="$LOG_DIR/${APP}_phase1_baseline.log"
    echo "[*] Phase 1: Baseline GET/SET (mixed workload)" >> "$LOG1"

    memtier_benchmark -s localhost -p "$MEMCACHED_PORT" \
        --protocol=memcache_text \
        --ratio=1:1 \
        --requests=5000 \
        -t 2 -c 10 \
        --data-size=64 \
        --key-minimum=1 \
        --key-maximum=10000 \
        --pipeline=5 \
        --hide-histogram \
        >> "$LOG1" 2>&1

    # -----------------------------
    # Phase 2
    # -----------------------------
    local LOG2="$LOG_DIR/${APP}_phase2_read.log"
    echo "[*] Phase 2: Read-heavy workload"

    memtier_benchmark -s localhost -p "$MEMCACHED_PORT" \
        --protocol=memcache_text \
        --ratio=1:10 \
        --requests=3000 \
        -t 2 -c 10 \
        >> "$LOG2" 2>&1

    # -----------------------------
    # Phase 3
    # -----------------------------
    local LOG3="$LOG_DIR/${APP}_phase3_write.log"
    echo "[*] Phase 3: Write-heavy workload"

    memtier_benchmark -s localhost -p "$MEMCACHED_PORT" \
        --protocol=memcache_text \
        --ratio=10:1 \
        --requests=3000 \
        -t 2 -c 10 \
        >> "$LOG3" 2>&1

    # -----------------------------
    # Phase 4
    # -----------------------------
    local LOG4="$LOG_DIR/${APP}_phase4_stress.log"
    echo "[*] Phase 4: Concurrency stress"

    memtier_benchmark -s localhost -p "$MEMCACHED_PORT" \
        --protocol=memcache_text \
        --ratio=1:1 \
        --requests=5000 \
        -t 4 -c 25 \
        >> "$LOG4" 2>&1

    syscall_diversity_phase
    syscall_discovery_phase
}

run_bind9_workload() {
    echo "[*] Phase 1: UDP resolution baseline..."
    for i in {1..20}; do
        dig @localhost google.com +short >/dev/null
    done

    echo "[*] Phase 2: TCP DNS stress..."
    for i in {1..20}; do
        dig +tcp @localhost google.com +short >/dev/null &
    done
    wait

    echo "[*] Phase 3: Mixed query types..."
    dig @localhost A google.com
    dig @localhost AAAA google.com
    dig @localhost MX google.com

    echo "[*] Phase 4: Burst query load..."
    for i in {1..100}; do
        dig @localhost google.com >/dev/null &
    done
    wait

    echo "[*] Phase 5: Timeout simulation..."
    timeout 0.2 dig @localhost google.com >/dev/null || true

    syscall_diversity_phase
}

syscall_diversity_phase() {
    echo "[*] Syscall diversity phase (forcing kernel coverage)..."

    dd if=/dev/urandom of=/tmp/test.bin bs=1M count=5 2>/dev/null
    stat /tmp/test.bin >/dev/null
    cat /tmp/test.bin >/dev/null

    mkdir -p /tmp/sys_test
    touch /tmp/sys_test/a /tmp/sys_test/b
    ls -la /tmp/sys_test >/dev/null

    sleep 1
}

syscall_pressure_phase() {
    echo "[*] Syscall pressure phase (scheduler + IO contention)..."

    # timer/syscall stress
    for i in {1..50}; do
        (
            curl -s http://localhost:8080 >/dev/null
            sleep 0.01
            date >/dev/null
        ) &
    done
    wait

    # file descriptor churn
    for i in {1..100}; do
        (exec 3<>/dev/tcp/localhost/8080 && exec 3<&-) &
    done
    wait

    # process scheduling stress
    for i in {1..30}; do
        (yes > /dev/null) &
    done
    sleep 1
    pkill yes
}

syscall_discovery_phase() {
    echo "[*] Syscall discovery phase..."

    # forces kernel path coverage
    find /tmp -type f >/dev/null 2>&1
    stat /etc/passwd >/dev/null
    getent hosts localhost >/dev/null
    ip addr >/dev/null 2>&1 || true

    # memory pressure
    python3 -c "x=[0]*1000000" >/dev/null 2>&1 || true

    # network metadata syscalls
    curl -I http://localhost:8080 >/dev/null 2>&1
}

check_violations() {
    local app=$1
    local profile_type=$2
    local container=$3

    local log_file="${LOG_DIR}/${app}_${profile_type}_seccomp.log"

    echo "[*] Checking kernel Seccomp violations..."

    # capture recent kernel seccomp logs
    violations=$(sudo dmesg | grep -i "seccomp" | grep -i "denied" | tail -n 20)

    if [ -z "$violations" ]; then
        echo -e "${GREEN}[PASS] No kernel Seccomp violations detected.${NC}"
        return 0
    fi

    echo -e "${RED}[FAIL] Kernel Seccomp violations found!${NC}"

    echo "$violations"

    # -----------------------------
    # extract syscall names (best-effort)
    # -----------------------------
    syscalls=$(echo "$violations" | grep -oP 'syscall=\K[0-9]+' || true)

    # optional: resolve names if you have mapping file
    if [ -n "$syscalls" ]; then
        echo -e "${YELLOW}[INFO] Blocked syscall numbers detected:${NC}"
        echo "$syscalls"
    fi

    # save full log
    {
        echo "=== APP: $app ==="
        echo "=== PROFILE: $profile_type ==="
        echo "=== TIMESTAMP ==="
        date
        echo
        echo "=== VIOLATIONS ==="
        echo "$violations"
        echo
    } > "$log_file"

    echo -e "${YELLOW}[SAVED] Log written to $log_file${NC}"
}

# --- MAIN RUNNER ---

test_profile() {
    local app=$1
    local profile_type=$2
    local image=$3
    local ports=$4
    local workload_func=$5
    
    local container_name="${app}_val"
    local profile_file="${PROFILE_DIR}/${app}_${profile_type}.json"
    
    echo -e "\n${BLUE}====================================================${NC}"
    echo -e "${BLUE} Testing ${app^^} with profile: ${profile_type^^}${NC}"
    echo -e "${BLUE}====================================================${NC}"
    
    if [ ! -f "$profile_file" ]; then
        echo -e "${YELLOW}[SKIP] Profile not found: $profile_file${NC}"
        return
    fi

    # 1. Cleanup
    docker rm -f "$container_name" >/dev/null 2>&1

    # 2. Start Container
    echo "[*] Starting container..."
    docker run -d --name "$container_name" \
        --security-opt seccomp="$profile_file" \
        $ports "$image" >/dev/null

    sleep 2 # Wait for entrypoint scripts to finish

    # 3. Startup Health Check
    if ! check_container_health "$container_name"; then
        docker rm -f "$container_name" >/dev/null 2>&1
        return
    fi

    # 4. Execute Workload
    if $workload_func "$container_name"; then
        echo -e "${GREEN}[PASS] Workload execution successful.${NC}"
    else
        echo -e "${RED}[FAIL] Workload execution failed.${NC}"
    fi

    # 5. Check Kernel Logs
    check_violations "$app" "$profile_type"check_violations "$app" "$profile_type" "$container_name"
    # 6. Cleanup
    docker rm -f "$container_name" >/dev/null 2>&1
}

# --- EXECUTION ROUTER ---

run_all_types() {
    local app=$1
    local image=$2
    local ports=$3
    local workload_func=$4

    test_profile "$app" "static" "$image" "$ports" "$workload_func"
    test_profile "$app" "dynamic" "$image" "$ports" "$workload_func"
    test_profile "$app" "hybrid" "$image" "$ports" "$workload_func"
}

case "$1" in
    nginx)
        run_all_types "nginx" "nginx:latest" "$NGINX_PORT" "run_nginx_workload"
        ;;
    memcached)
        run_all_types "memcached" "memcached:latest" "$MEMCACHED_PORT_MAPPING" "run_memcached_workload"
        ;;
    bind9)
        run_all_types "bind9" "ubuntu/bind9:latest" "$BIND9_PORT" "run_bind9_workload"
        ;;
    all)
        for app in nginx memcached bind9; do
            run "$app"
        done
        ;;
    *)
        echo "Usage: ..."
        ;;
esac

echo -e "\n${GREEN}[*] Matrix Validation Complete!${NC}"