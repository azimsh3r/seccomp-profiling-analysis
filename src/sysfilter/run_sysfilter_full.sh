#!/bin/bash

# --- CONFIGURATION ---
SYSFILTER_DIR="/home/vboxuser/Desktop/syscall-thesis/sysfilter/extraction"
EXTRACTOR="$SYSFILTER_DIR/app/build_x86_64/sysfilter_extract"
RESULTS_DIR="./results/static"
TEMP_DIR="./static_temp"

# Define targets: "ContainerName:BinaryPath:OutputName"
TARGETS=(
    "nginx-container:/usr/sbin/nginx:nginx"
    "mysql-container:/usr/sbin/mysqld:mysql"
    "memcached-container:/usr/bin/memcached:memcached"
    "bind9-container:/usr/sbin/named:bind9"
)

# 1. Prepare Environment
mkdir -p "$RESULTS_DIR"
mkdir -p "$TEMP_DIR"

echo "[+] Starting Static Extraction Pipeline..."

for ENTRY in "${TARGETS[@]}"; do
    IFS=":" read -r CONTAINER BIN_PATH OUT_NAME <<< "$ENTRY"
    
    echo "------------------------------------------------"
    echo "[*] TARGET: $OUT_NAME"
    
    # Create a specific sub-folder for this target's files
    WORK_DIR="$TEMP_DIR/$OUT_NAME"
    mkdir -p "$WORK_DIR"

    # --- SECTION: BINARY FETCHING ---
    # (Comment this block out in the future if you want to reuse local files)
    echo "[+] Fetching binary from $CONTAINER..."
    sudo docker cp "$CONTAINER:$BIN_PATH" "$WORK_DIR/$OUT_NAME.bin"
    
    echo "[+] Fetching shared libraries (so sysfilter sees libc/ssl calls)..."
    # This magic line asks the container for the library paths and copies them all out
    sudo docker exec "$CONTAINER" ldd "$BIN_PATH" | awk '{if ($(NF-1) ~ /^\//) print $(NF-1)}' | xargs -I {} docker cp "$CONTAINER:{}" "$WORK_DIR/"
    # --- END FETCHING ---

    # --- SECTION: EXTRACTION ---
    echo "[+] Running sysfilter_extract on $OUT_NAME..."
    
    # We move into the directory so sysfilter finds the libraries sitting next to the binary
    pushd "$WORK_DIR" > /dev/null
    $EXTRACTOR -o "../../$RESULTS_DIR/$OUT_NAME.json" "./$OUT_NAME.bin"
    
    if [ $? -eq 0 ]; then
        echo "[SUCCESS] Policy saved to $RESULTS_DIR/$OUT_NAME.json"
    else
        echo "[ERROR] sysfilter failed for $OUT_NAME"
    fi
    popd > /dev/null
done

# --- SECTION: CLEANUP ---
echo "------------------------------------------------"
echo "[+] Cleaning up temporary binaries and libraries..."
rm -rf "$TEMP_DIR"
echo "[+] All tasks complete. Results are in $RESULTS_DIR"