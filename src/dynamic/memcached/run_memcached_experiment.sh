#!/bin/bash
# 1. Load configuration
if [ -f info.env ]; then
    export $(grep -v '^#' info.env | xargs)
    echo "[+] Variables loaded from info.env"
else
    echo "[!] Error: info.env not found!"
    exit 1
fi

# 2. Start the Profiler
echo "[+] Starting Profiler for Memcached..."
sudo -b python3 profiler.py 
sleep 65

# # --- PHASE 1: Protocol Breadth (Text vs Binary) ---
echo "[+] Phase 1: Comparing Text vs Binary Protocol syscalls..."
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --requests=5000
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_binary --requests=5000

# --- PHASE 2: Slab Allocation (Small vs Large) ---
# We use 900KB instead of 1MB to avoid "Object too large" errors with key overhead.
echo "[+] Phase 2: Forcing Slab 1 (32B) vs Large Slab (900KB) allocations..."
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --data-size=32 --requests=10000
# Using fewer clients (--clients=10) for large payloads prevents buffer overflows
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text \
  --data-size=900000 --requests=500 --timeout=10000 --clients=10


# --- PHASE 3: THE "GOLD MINE" - Forced Eviction ---
# Flooding the cache to trigger the LRU Reclaim path.
echo "[+] Phase 3: Forcing LRU Eviction (Memory Reclaim Path)..."
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --data-size=1024 --ratio=1:0 \
  --requests=20000 --key-pattern=R:R

# --- PHASE 4: Background Thread Maintenance (LRU Crawler) ---
echo "[+] Phase 4: Triggering LRU Crawler & Background Maintenance..."
echo "lru_crawler manage on" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
echo "lru_crawler metadump all" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
echo "stats items" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
echo "stats slabs" | nc -w 1 $MEMCACHED_HOST $MEMCACHED_PORT

# --- PHASE 5: Concurrency & Lock Contention ---
echo "[+] Phase 5: High Concurrency (Lock Contention & Thread Stress)..."
memtier_benchmark -s $MEMCACHED_HOST -p $MEMCACHED_PORT -P memcache_text --threads=4 --clients=100 --requests=2000

# --- PHASE 6: Networking Edge Cases (UDP & Timeouts) ---
echo "[+] Phase 6: UDP and Partial Request timeouts..."
echo -en "\x00\x00\x00\x00\x00\x01\x00\x00stats\r\n" | nc -u -w 1 $MEMCACHED_HOST $MEMCACHED_PORT
(echo -n "set timeout_key 0 0 10"; sleep 2) | nc -w 3 $MEMCACHED_HOST $MEMCACHED_PORT > /dev/null

echo "[+] Experiment Complete."
sudo pkill -SIGINT -f profiler.py