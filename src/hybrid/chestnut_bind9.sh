#!/bin/bash
set -e

# --- DIRECTORIES ---
BASE_DIR=$(pwd)
LOG_DIR="$BASE_DIR/experiment_logs"
LOCAL_CONF="$BASE_DIR/local_conf"

mkdir -p "$LOG_DIR" "$LOCAL_CONF"

# Load info.env
[ -f info.env ] && export $(grep -v '^#' info.env | xargs)

BIN_PATH=$(which named 2>/dev/null || echo "/usr/sbin/named")
TRACE_PORT=8053

# --- 1. GENERATE DUMMY ZONE (Fixes Timeouts) ---
## --- 2. GENERATE ISOLATED CONFIG ---
echo "[*] Generating isolated named.conf..."
cat <<EOF > "$LOCAL_CONF/named.conf"
options {
    directory "$LOCAL_CONF";
    pid-file "$LOCAL_CONF/named.pid";
    session-keyfile "$LOCAL_CONF/session.key";
    allow-query { any; };
    recursion no;
    listen-on port $TRACE_PORT { 127.0.0.1; };
};

# Hardcoded zone to avoid script variable errors
zone "test.local" {
    type master;
    file "$LOCAL_CONF/db.test";
};
EOF

echo "[*] Generating dummy zone file..."
cat <<EOF > "$LOCAL_CONF/db.test"
\$TTL 60
@ IN SOA ns1.test.local. admin.test.local. (1 60 60 60 60)
@ IN NS ns1.test.local.
ns1 IN A 127.0.0.1
www IN A 1.2.3.4
EOF

# Ensure the new zone file is readable
chmod 666 "$LOCAL_CONF/db.test"

# --- 2. PERMISSIONS ---
sudo chmod -R 777 "$LOCAL_CONF"
sudo aa-complain /usr/sbin/named || true

# --- 3. LAUNCH ---
echo "--- [STEP 2] DYNAMIC REFINEMENT ---"
export TOOL="true"                                
export LOGFILE="$LOG_DIR/bind9_dynamic.log"    

# Ensure logfile exists and is writable before starting
touch "$LOGFILE"
chmod 666 "$LOGFILE"

echo "[!] Launching BIND9 under Dynalyzer..."
sudo -E "$BASE_DIR/Dynalyzer/dynalyzer" "$BIN_PATH" -g -c "$LOCAL_CONF/named.conf" -u $(whoami) &
DYNA_PID=$!

sleep 10

# --- 4. WORKLOAD ---
echo "--- [STEP 3] STARTING DNS WORKLOAD ---"
# We query www.$DOMAIN_TEST because we actually defined it locally!
[ -f dns_queries.txt ] && rm dns_queries.txt
for i in {1..100}; do echo "www.$DOMAIN_TEST A" >> dns_queries.txt; done

dnsperf -s 127.0.0.1 -p $TRACE_PORT -d dns_queries.txt -c 10 -l 10 -Q 1000 || echo "Workload failed"

# --- 5. THE FIX: GRACEFUL TERMINATION ---
echo "--- [STEP 4] FINALIZING ---"
# UNCOMMENTED: We MUST send INT to trigger the log save
echo "[*] Sending SIGINT to save logs..."
sudo kill -INT $DYNA_PID

# Wait for it to exit gracefully
timeout 15 tail --pid=$DYNA_PID -f /dev/null || (echo "[!] Forced kill" && sudo kill -9 $DYNA_PID)

# --- 6. VERIFY ---
if [ -s "$LOGFILE" ]; then
    echo "[+] SUCCESS: Captured $(wc -l < "$LOGFILE") syscalls!"
    python3 merge_policy.py bind9
else
    echo "[!] ERROR: Log is still empty. Check if Dynalyzer is actually running."
fi