#!/bin/bash
SYSFILTER_DIR="/home/vboxuser/Desktop/syscall-thesis/sysfilter/extraction"
EXTRACTOR="$SYSFILTER_DIR/app/build_x86_64/sysfilter_extract"
RESULTS_DIR="./results/static"
TEMP_DIR="./static_temp/mysql"

mkdir -p "$RESULTS_DIR" "$TEMP_DIR"

echo "[+] Starting MySQL Container..."
sudo docker compose up -d mysql-container
sleep 20

echo "[+] Installing Debug Symbols (Oracle Linux)..."
sudo docker exec -u 0 mysql-container microdnf install -y mysql-community-server-debug

echo "[+] Fetching Binary and Libraries..."
sudo docker cp mysql-container:/usr/sbin/mysqld "$TEMP_DIR/mysql.bin"
sudo docker exec mysql-container ldd /usr/sbin/mysqld | awk '{if ($(NF-1) ~ /^\//) print $(NF-1)}' | xargs -I {} sudo docker cp mysql-container:{} "$TEMP_DIR/"

echo "[+] Running Sysfilter Analysis..."
pushd "$TEMP_DIR" > /dev/null
$EXTRACTOR -o "../../$RESULTS_DIR/mysql.json" "./mysql.bin"
popd > /dev/null

echo "[+] Cleaning up..."
sudo docker compose stop mysql-container
rm -rf "$TEMP_DIR"
echo "[SUCCESS] MySQL analysis complete."