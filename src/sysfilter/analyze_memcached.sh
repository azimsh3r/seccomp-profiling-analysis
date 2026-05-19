#!/bin/bash

# --- 1. SETTINGS ---
# Use absolute paths so pushd/popd never breaks the output
BASE_DIR=$(pwd)
SYSFILTER_DIR="/home/vboxuser/Desktop/syscall-thesis/sysfilter/extraction"
EXTRACTOR="$SYSFILTER_DIR/app/build_x86_64/sysfilter_extract"
RESULTS_DIR="$BASE_DIR/results/static"

# Target Configuration
OUT_NAME="memcached"
CONTAINER="memcached-container"
BIN_PATH="/usr/local/bin/memcached"  # Ensure this is correct via 'docker exec which'

TEMP_DIR="$BASE_DIR/static_temp/$OUT_NAME"

# --- 2. ENVIRONMENT PREP ---
mkdir -p "$RESULTS_DIR" "$TEMP_DIR"
sudo chown -R $USER:$USER "$RESULTS_DIR"

echo "[+] Starting $OUT_NAME container..."
sudo docker compose up -d "$CONTAINER"
sleep 5

# --- 3. BINARY & LIBRARY FETCHING ---
echo "[+] Fetching binary..."
sudo docker cp "$CONTAINER:$BIN_PATH" "$TEMP_DIR/$OUT_NAME.bin"

echo "[+] Resolving and fetching shared libraries..."
# We use ldd to find the links, then readlink -f to get the REAL file to avoid invalid symlinks
LIBS=$(sudo docker exec "$CONTAINER" ldd "$BIN_PATH" | awk '{print $(NF-1)}' | grep /)
for LIB in $LIBS; do
    REAL_LIB=$(sudo docker exec "$CONTAINER" readlink -f "$LIB")
    sudo docker cp "$CONTAINER:$REAL_LIB" "$TEMP_DIR/"
done

# CRITICAL: Force-fetch NSS backends to prevent Sysfilter Assertion Crash
echo "[+] Force-fetching NSS backends (NSSFuncsPass fix)..."
sudo docker exec "$CONTAINER" find /lib /usr/lib -name "libnss*" | xargs -I {} sudo docker cp "$CONTAINER:{}" "$TEMP_DIR/"

# --- 4. SYSFILTER ANALYSIS ---
echo "[+] Running Sysfilter Analysis..."
cd "$TEMP_DIR"

# Run extractor and capture exit code
$EXTRACTOR -o "$RESULTS_DIR/$OUT_NAME.json" "./$OUT_NAME.bin"
EXT_STATUS=$?

# --- 5. VERIFICATION & CLEANUP ---
if [ $EXT_STATUS -eq 0 ] && [ -s "$RESULTS_DIR/$OUT_NAME.json" ]; then
    echo "------------------------------------------------"
    echo "[SUCCESS] Static policy saved to $RESULTS_DIR/$OUT_NAME.json"
    echo "[*] Syscall count: $(grep -o ',' "$RESULTS_DIR/$OUT_NAME.json" | wc -l)"
    echo "------------------------------------------------"
    
    echo "[+] Cleaning up..."
    cd "$BASE_DIR"
    sudo docker compose stop "$CONTAINER"
    rm -rf "$TEMP_DIR"
else
    echo "------------------------------------------------"
    echo "[ERROR] Extraction failed for $OUT_NAME."
    echo "[!] Exit Code: $EXT_STATUS"
    echo "[!] Check if $TEMP_DIR contains all libnss files."
    echo "------------------------------------------------"
    cd "$BASE_DIR"
    exit 1
fi