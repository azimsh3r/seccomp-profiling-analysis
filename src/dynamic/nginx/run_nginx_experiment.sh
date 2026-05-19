#!/bin/bash

# 1. Load the token and URL from info.env
if [ -f info.env ]; then
    export $(grep -v '^#' info.env | xargs)
    echo "[+] Variables loaded from info.env"
else
    echo "[!] Error: info.env not found!"
    exit 1
fi

# --- STEP 1.5: BOOTSTRAP INFRASTRUCTURE ---
# We do this BEFORE profiling to ensure the user and repo exist.
echo "[+] Ensuring Gitea objects exist..."
docker exec -u 1000 gitea-nginx gitea admin user create --username vboxuser --password password123 --email vboxuser@example.com --admin || true
docker exec -u 1000 gitea-nginx gitea admin repo create --username vboxuser --name thesis-test || true

# 2. Start the Profiler in the background
echo "[+] Starting Profiler..."
sudo -b python3 profiler.py

# 3. Wait for the Profiler to finish its 'Booting' phase
echo "[+] Waiting 65 seconds for Booting phase to complete..."
sleep 65

TOKEN=f7ed2c9a1db603c8d46c6671e1e97ebd4e9a17fc

python3 inject_header.py

# In your run_workload.sh, add this before the Newman run:
sed -i 's/:task", "value": "string"/:task", "value": "git_gc_repos"/g' gitea_fixed.json

chmod +x bootstrap_gitea.sh
./bootstrap_gitea.sh

python3 power_wash_json.py

echo "[+] Starting Newman API Workload (Running Phase)..."
newman run gitea_fixed.json \
  --env-var "baseUrl=$BASE_URL" \
  --env-var "token=$TOKEN" \
  --env-var "user-id=2" \
  --env-var "username=string" \
  --env-var "owner=string" \
  --env-var "repo=string" \
  --env-var "org=string" \
  -n 20

echo "[+] PHASE 2: Running wrk (High Concurrency & Shared Memory Testing)..."
# Increased connections to trigger futex/locking syscalls
wrk -t4 -c100 -d20s http://localhost:8080/

echo "[+] PHASE 3: Fuzzing Nginx (Security & Edge Case Test)..."
ffuf -w fuzz_list.txt -u http://localhost:8080/FUZZ -t 10 -mc all
ffuf -w fuzz_list.txt -u http://localhost:8080/api/v1/user -H "Authorization: token FUZZ" -t 10 -mc all

echo "[+] PHASE 4: Specific Protocol & OS Interaction (Sendfile/Gzip/HTTP2)..."
docker exec gitea-nginx sh -c "mkdir -p /usr/share/nginx/html/static && dd if=/dev/urandom of=/usr/share/nginx/html/static/large-file.zip bs=1M count=10"

# Trigger Gzip and HTTP/2 paths
curl -I -L -H "Accept-Encoding: gzip" http://localhost:8080/
curl -I --http2 http://localhost:8080/ 2>/dev/null

# Trigger Directory Indexing and Static Large File paths (sendfile syscall)
curl http://localhost:8080/static/large-file.zip -o /dev/null

# Trigger Network Timeout syscalls (Slowloris simulation)
echo "[+] Triggering Network Timeout paths..."
exec 3<>/dev/tcp/localhost/8080
sleep 5
exec 3<&-

echo "[+] PHASE 5: Process & Log Management (Signals)..."
# Force Nginx to respawn a worker (triggers clone/wait4)
docker exec gitea-nginx pkill -f "nginx: worker process"

# Trigger Log Rotation Syscalls (CRITICAL for long-term stability)
docker exec gitea-nginx kill -USR1 1
docker exec gitea-nginx nginx -s reload
docker exec gitea-mysql mysqladmin flush-logs

echo "[+] Testing Large File I/O (Simulated Backup/Disk Stress)..."
dd if=/dev/urandom of=large_test.bin bs=1M count=50
docker cp large_test.bin gitea:/tmp/

echo "[+] Triggering Error Logging paths..."
wrk -t1 -c20 -d5s http://localhost:8080/this-file-does-not-exist

# --- CHAOS PHASE ---
echo "[+] Entering Chaos Phase (Signals & Unauthorized Access)..."
docker exec gitea-nginx nginx -s reload
curl -X POST http://localhost:8080/invalid-endpoint-triggering-405
curl -u admin:wrongpass http://localhost:8080/api/v1/user

echo "[+] Workload complete. Waiting 5s for logs to flush..."
sleep 5

# 5. Stop the Profiler
echo "[+] Sending stop signal to Profiler..."
sudo pkill -SIGINT -f profiler.py

echo "[+] Experiment Finished. Check the ./results directory."