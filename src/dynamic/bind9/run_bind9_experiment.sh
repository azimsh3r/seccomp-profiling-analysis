#!/bin/bash

# 1. Load configuration
if [ -f info.env ]; then
    # Use 'allexport' to ensure variables are available to subshells
    set -a
    source info.env
    set +a
    echo "[+] Variables loaded from info.env"
else
    echo "[!] Error: info.env not found!"
    exit 1
fi

# Ensure BIND_CONTAINER is set (fallback to 'bind9' if empty)
BIND_CONTAINER=${BIND_CONTAINER:-bind9}

# 2. Start the Profiler
echo "[+] Starting Profiler for BIND9..."
sudo -b python3 profiler.py 
# Reduced sleep: 65s is long; 5-10s is usually enough to let the profiler initialize
sleep 10

# --- PHASE 1: Controlled UDP Query Load ---
echo "[+] Phase 1: Controlled UDP queries (dnsperf)..."
[ -f dns_queries.txt ] && rm dns_queries.txt

# Create diverse queries
for i in {1..100}; do
    echo "test$i.$DOMAIN_TEST A" >> dns_queries.txt
done

# FIX: Added -Q (Limit queries per second) and -t (increase timeout per query)
# -Q 1000 ensures we don't overwhelm the thread pool immediately
dnsperf -s $DNS_SERVER -p $DNS_PORT -d dns_queries.txt -c 10 -l 20 -Q 1000

# --- PHASE 2: TCP & Zone Transfers (AXFR) ---
echo "[+] Phase 2: TCP Protocol and Zone Transfer syscalls..."
# FIX: Added +time=5 to prevent dig from hanging/timing out too early
dig @$DNS_SERVER -p $DNS_PORT $DOMAIN_TEST AXFR +tcp +time=5

# --- PHASE 3: DNSSEC & Cryptography ---
echo "[+] Phase 3: DNSSEC Validation..."
dig @$DNS_SERVER -p $DNS_PORT . DNSKEY +dnssec +multi +time=5

# --- PHASE 4: Administrative & Cache Control ---
echo "[+] Phase 4: Signaling and Cache Flushes..."
# FIX: Using the container variable correctly. 
# Ensure your info.env has BIND_CONTAINER=the_actual_name
docker exec $BIND_CONTAINER rndc reload || echo "[!] Reload failed"
docker exec $BIND_CONTAINER rndc flush || echo "[!] Flush failed"

# --- PHASE 5: Protocol Fuzzing ---
echo "[+] Phase 5: Fuzzing DNS UDP port..."
for i in {1..20}; do 
  echo -e "\x00\x00\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x05NOTADNS\x00\x00\x01\x00\x01" | nc -u -w 1 $DNS_SERVER $DNS_PORT
done

# --- PHASE 6: Dynamic DNS Update ---
echo "[+] Phase 6: Executing Dynamic DNS Update..."
cat <<EOF > update.txt
server $DNS_SERVER $DNS_PORT
zone $DOMAIN_TEST
update add new-service.$DOMAIN_TEST 60 A 10.0.0.50
show
send
EOF

# Note: This may still return 'NOTAUTH' unless BIND is configured to allow updates
nsupdate update.txt

echo "[+] Experiment Complete. Cleaning up..."
rm -f dns_queries.txt update.txt
sudo pkill -SIGINT -f profiler.py