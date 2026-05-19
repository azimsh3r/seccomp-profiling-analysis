#!/bin/bash
# ==============================================================================
# Chestnut Hybrid: MySQL Scalable Profiler (Fixed for Permissions & Env)
# ==============================================================================
set -e
export PATH=$PATH:/sbin:/usr/sbin

BASE_DIR=$(pwd)
LOG_DIR="$BASE_DIR/experiment_logs"
mkdir -p "$LOG_DIR"

# FIX 1: Use the local binary to avoid "NoneType" and permission errors
BIN_PATH="$BASE_DIR/local_binaries/mysqld"

# FIX 2: Load and explicitly export variables for sudo sub-processes
if [ -f info.env ]; then
    source ./info.env
    export MYSQL_HOST MYSQL_PORT MYSQL_USER MYSQL_PASSWORD MYSQL_DB MYSQL_ROOT_PASSWORD
    echo "[+] Variables loaded and exported from info.env"
else
    echo "[!] Error: info.env not found! Cannot proceed with MySQL workload."
    exit 1
fi

# --- PHASE 1: STATIC ANALYSIS ---
echo "--- [STEP 1] STATIC PROFILING ---"
# We run this on the local copy where we have write permissions
python3 "$BASE_DIR/Binalyzer/syscalls.py" "$BIN_PATH" || true

# --- PHASE 2: DYNAMIC REFINEMENT ---
echo "--- [STEP 2] DYNAMIC REFINEMENT (DYNALYZER) ---"
export TOOL="true"
export LOGFILE="$LOG_DIR/mysql_dynamic.log"
export DEBUG=0

# Clean up any stuck processes
sudo fuser -k ${MYSQL_PORT}/tcp >/dev/null 2>&1 || true

echo "[!] Launching mysqld under Dynalyzer..."
# FIX 3: Use 'sudo -E' to pass the exported environment variables into the tracer
LAUNCH_ARGS=(--no-defaults --datadir=/tmp/mysql_thesis --socket=/tmp/mysql.sock --port=${MYSQL_PORT} --user=$(whoami))
mkdir -p /tmp/mysql_thesis

sudo -E "$BASE_DIR/Dynalyzer/dynalyzer" "$BIN_PATH" "${LAUNCH_ARGS[@]}" &
DYNA_PID=$!
echo "[*] Waiting 15s for MySQL initialization..."
sleep 15

# --- PHASE 3: COMPLEX WORKLOAD ---
echo "--- [STEP 3] RUNNING WORKLOAD PHASES ---"

RUN_WORKLOAD() {
    # FIX 4: Explicitly pass variables to sysbench to ensure they aren't lost
    echo "[+] Phase 0: Sysbench Prepare..."
    sysbench oltp_read_write --db-driver=mysql \
      --mysql-host=$MYSQL_HOST --mysql-port=$MYSQL_PORT \
      --mysql-user=$MYSQL_USER --mysql-password=$MYSQL_PASSWORD \
      --mysql-db=$MYSQL_DB --tables=5 --table-size=1000 --threads=16 prepare

    echo "[+] Phase 1: High-Concurrency Load..."
    sysbench oltp_read_write --db-driver=mysql \
      --mysql-host=$MYSQL_HOST --mysql-port=$MYSQL_PORT \
      --mysql-user=$MYSQL_USER --mysql-password=$MYSQL_PASSWORD \
      --mysql-db=$MYSQL_DB --tables=5 --table-size=1000 --threads=16 --time=30 run

    echo "[+] Phase 2: Maintenance & Signal Management..."
    # Using '|| true' ensures the script continues even if one docker command fails
    docker exec mysql-profile mysqlcheck -u root -p$MYSQL_ROOT_PASSWORD --all-databases || true
    docker kill -s HUP mysql-profile || true

    echo "[+] Phase 3: Cleanup..."
    sysbench oltp_read_write --db-driver=mysql \
      --mysql-host=$MYSQL_HOST --mysql-port=$MYSQL_PORT \
      --mysql-user=$MYSQL_USER --mysql-password=$MYSQL_PASSWORD \
      --mysql-db=$MYSQL_DB cleanup
}

RUN_WORKLOAD

# --- PHASE 4: MERGE ---
echo "--- [STEP 4] FINALIZING ---"
sudo kill -INT $DYNA_PID
wait $DYNA_PID || true

# Run the merge script for mysql
python3 merge_policy.py mysql

echo "--- EXPERIMENT COMPLETE ---"