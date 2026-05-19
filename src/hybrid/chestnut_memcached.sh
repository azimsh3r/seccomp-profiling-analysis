#!/bin/bash
set -e

# --- DIRECTORIES ---
BASE_DIR=$(pwd)
MOD_DIR="$BASE_DIR/modified_binaries"
LOG_DIR="$BASE_DIR/experiment_logs"
CACHED_DIR="$BASE_DIR/cached_results"

mkdir -p "$MOD_DIR" "$LOG_DIR" "$CACHED_DIR"

# 1. Load configuration from info.env
if [ -f info.env ]; then
    export $(grep -v '^#' info.env | xargs)
    echo "[+] Variables loaded from info.env"
else
    echo "[!] Error: info.env not found!"
    exit 1
fi

# --- PHASE 0: CLEANUP ---
echo "[*] Cleaning up existing processes on port $MEMCACHED_PORT..."
sudo fuser -k $MEMCACHED_PORT/tcp >/dev/null 2>&1 || true
# Ensure the log file is fresh
rm -f "$LOG_DIR/memcached_dynamic.log"

# Binary path (using your extracted local binary)
BIN_PATH="$BASE_DIR/local_binaries/memcached"
LAUNCH_FLAGS=(-m 64 -u $(whoami) -p $MEMCACHED_PORT -v)

# --- PHASE 1: STATIC ANALYSIS ---
echo "--- [STEP 1] STATIC PROFILING ---"
python3 "$BASE_DIR/Binalyzer/syscalls.py" "$BIN_PATH" || true

# --- PHASE 2: DYNAMIC REFINEMENT (DYNALYZER) ---
echo "--- [STEP 2] DYNAMIC REFINEMENT ---"
export TOOL="true"                                # Auto-accept new syscalls
export LOGFILE="$LOG_DIR/memcached_dynamic.log"    # Log destination
export DEBUG=0                                    # Set to 1 for console noise

echo "[!] Launching Memcached under Dynalyzer tracer..."
sudo -E "$BASE_DIR/Dynalyzer/dynalyzer" "$BIN_PATH" "${LAUNCH_FLAGS[@]}" &

DYNA_PID=$!
echo "[*] Waiting 10s for Memcached to initialize (PID: $DYNA_PID)..."
sleep 10

# --- PHASE 3: WORKLOAD (MEMTIER) ---

# echo "[+] Phase 1: Comparing Text vs Binary Protocol syscalls..."
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --requests=1000
# memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_binary --requests=5000

# echo "[+] Phase 2: Forcing Slab 1 (32B) vs Large Slab (900KB) allocations..."
# memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --data-size=32 --requests=10000
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text \
  --data-size=900000 --requests=100 --clients=10

# echo "[+] Phase 3: Forcing LRU Eviction (Memory Reclaim Path)..."
# memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --data-size=1024 --ratio=1:0 \
#   --requests=20000 --key-pattern=R:R

echo "[+] Phase 4: Triggering LRU Crawler & Background Maintenance..."
echo "lru_crawler manage on" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
echo "lru_crawler metadump all" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
echo "stats items" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
echo "stats slabs" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT

# echo "[+] Phase 5: High Concurrency (Lock Contention & Thread Stress)..."
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --threads=4 --clients=100 --requests=500

echo "[+] Phase 6: UDP and Partial Request timeouts..."
echo -en "\x00\x00\x00\x00\x00\x01\x00\x00stats\r\n" | nc -u -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
(echo -n "set timeout_key 0 0 10"; sleep 2) | nc -w 3 $MEMCACHED_HOST $MEMCACHED_PORT > /dev/null

# --- PHASE 4: SAVE & EXIT ---
echo "--- [STEP 4] FINALIZING ---"
echo "[*] Sending SIGINT to Dynalyzer to save logs..."
sudo kill -INT $DYNA_PID

# Wait for the tracer to finish its cleanup
wait $DYNA_PID || true
sleep 2

# Final Deduplication
python3 merge_policy.py memcached

echo "--- EXPERIMENT COMPLETE ---"