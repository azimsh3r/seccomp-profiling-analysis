#!/bin/bash
SYSFILTER_DIR="/home/vboxuser/Desktop/syscall-thesis/sysfilter/extraction"
EXTRACTOR="$SYSFILTER_DIR/app/build_x86_64/sysfilter_extract"
RESULTS_DIR="./results/static"
TEMP_DIR="./static_temp/bind9"

mkdir -p "$RESULTS_DIR" "$TEMP_DIR"

echo "[+] Starting BIND9 Container..."
sudo docker compose up -d bind9-container
sleep 15

echo "[+] Installing Debug Symbols..."
sudo docker exec -u 0 bind9-container apt-get update
sudo docker exec -u 0 bind9-container apt-get install -y bind9-dbgsym

echo "[+] Fetching Binary and Libraries..."
sudo docker cp bind9-container:/usr/sbin/named "$TEMP_DIR/bind9.bin"
sudo docker exec bind9-container ldd /usr/sbin/named | awk '{if ($(NF-1) ~ /^\//) print $(NF-1)}' | xargs -I {} sudo docker cp bind9-container:{} "$TEMP_DIR/"

echo "[+] Running Sysfilter Analysis..."
pushd "$TEMP_DIR" > /dev/null
$EXTRACTOR -o "../../$RESULTS_DIR/bind9.json" "./bind9.bin"
popd > /dev/null

echo "[+] Cleaning up..."
sudo docker compose stop bind9-container
rm -rf "$TEMP_DIR"
echo "[SUCCESS] BIND9 analysis complete."