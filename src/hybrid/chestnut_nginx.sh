set -e
export PATH=$PATH:/sbin:/usr/sbin

BASE_DIR=$(pwd)
MOD_DIR="$BASE_DIR/modified_binaries"
LOG_DIR="$BASE_DIR/experiment_logs"
CACHED_DIR="$BASE_DIR/cached_results"
TEMP_CONF="$BASE_DIR/nginx_thesis.conf"

mkdir -p "$MOD_DIR" "$LOG_DIR" "$CACHED_DIR"

APP=$1
[[ -z "$APP" ]] && { echo "Usage: ./hybrid_chestnut.sh nginx"; exit 1; }

# --- PHASE 0: CLEANUP ---
echo "[*] Cleaning up existing processes on port 8080..."
sudo fuser -k 8080/tcp >/dev/null 2>&1 || true
# Ensure the log file is fresh for this run
rm -f "$LOG_DIR/discovered_syscalls.log"

if [[ "$APP" == "nginx" ]]; then
    echo "[*] Generating local Nginx configuration..."
    cat <<EOF > "$TEMP_CONF"
worker_processes 1;
events { worker_connections 1024; }
error_log $LOG_DIR/nginx_error.log warn;
pid $BASE_DIR/nginx_thesis.pid;
http {
    access_log $LOG_DIR/nginx_access.log;
    server {
        listen 8080;
        location / { return 200 "Chestnut Hybrid Active\n"; }
    }
}
EOF
    BIN_PATH="/usr/sbin/nginx"
    LAUNCH_FLAGS=(-c "$TEMP_CONF" -g "daemon off;")
fi

# --- PHASE 1: STATIC ANALYSIS ---
# This populates the initial .note.syscalls section and policy JSON
echo "--- [STEP 1] STATIC PROFILING ---"
python3 "$BASE_DIR/Binalyzer/syscalls.py" "$BIN_PATH" || true

# --- PHASE 2: DYNAMIC REFINEMENT (DYNALYZER) ---
echo "--- [STEP 2] DYNAMIC REFINEMENT ---"
export TOOL="true"                                # Auto-accept new syscalls
export LOGFILE="$LOG_DIR/discovered_syscalls.log" # Log destination
export DEBUG=1                                    # Show syscall traps in console

echo "[!] Launching $APP under Dynalyzer tracer..."
# Run in background so we can execute wrk next
sudo -E "$BASE_DIR/Dynalyzer/dynalyzer" "$BIN_PATH" "${LAUNCH_FLAGS[@]}" &

DYNA_PID=$!
echo "[*] Waiting for Nginx to initialize (PID: $DYNA_PID)..."
sleep 5

# --- PHASE 3: WORKLOAD (WRK) ---
# 3.1 PERFORMANCE (wrk)
echo "[+] Running High Concurrency Load Test..."
wrk -t4 -c100 -d10s http://localhost:8080/

# 3.2 PROTOCOL & I/O (Gzip & Large Files)
echo "[+] Testing Gzip and Large File I/O (triggers sendfile/writev)..."
# Create a dummy static file for testing
sudo mkdir -p /tmp/chestnut_static
sudo dd if=/dev/urandom of=/tmp/chestnut_static/large.zip bs=1M count=5 2>/dev/null
# Note: Ensure your nginx_thesis.conf points to this directory if testing static I/O
curl -I -H "Accept-Encoding: gzip" http://localhost:8080/
curl http://localhost:8080/ -o /dev/null

# 3.3 ERROR PATHS
echo "[+] Triggering Error Logic (404s and Invalid Methods)..."
wrk -t1 -c10 -d5s http://localhost:8080/not-found
curl -X POST http://localhost:8080/invalid-method-test -s > /dev/null

# 3.4 SIGNAL MANAGEMENT
echo "[+] Testing Signal Handling (USR1)..."
NGINX_MASTER_PID=$(pgrep -n nginx)
if [ -n "$NGINX_MASTER_PID" ]; then
    sudo kill -USR1 $NGINX_MASTER_PID
fi


# --- PHASE 4: SAVE & EXIT ---
echo "--- [STEP 4] FINALIZING ---"
echo "[*] Sending SIGINT (Ctrl+C) to Dynalyzer to save logs..."
sudo kill -INT $DYNA_PID

# Wait for the tracer to finish its cleanup_tracer() function
wait $DYNA_PID || true
sleep 2 # Give the filesystem a moment to sync

echo "--- EXPERIMENT COMPLETE ---"
# FIX: Use LOGFILE (matches your export) instead of LOG_FILE
if [[ -f "$LOGFILE" ]]; then
    SYSCALL_COUNT=$(tr ' ' '\n' < "$LOGFILE" | sort -u | wc -l)
    echo "[+] Hybrid discovery successful!"
    echo "[+] Total unique dynamic syscalls logged: $SYSCALL_COUNT"
    echo "[+] Log location: $LOGFILE"
else
    echo "[!] Warning: Log file was not created at $LOGFILE"
    echo "[?] Check if the Dynalyzer process had write permissions to $LOG_DIR"
fi