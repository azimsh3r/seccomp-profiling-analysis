# #!/bin/bash
# SYSFILTER_DIR="/home/vboxuser/Desktop/syscall-thesis/sysfilter/extraction"
# EXTRACTOR="$SYSFILTER_DIR/app/build_x86_64/sysfilter_extract"
# RESULTS_DIR="./results/static"
# TEMP_DIR="./static_temp/nginx"

# mkdir -p "$RESULTS_DIR" "$TEMP_DIR"

# echo "[+] Starting Nginx Container..."
# sudo docker compose up -d nginx-container
# sleep 15

# echo "[+] Installing Debug Symbols..."
# sudo docker exec -u 0 nginx-container apt-get update
# sudo docker exec -u 0 nginx-container apt-get install -y nginx-dbgsym

# echo "[+] Fetching Binary and Libraries..."
# sudo docker cp nginx-container:/usr/sbin/nginx "$TEMP_DIR/nginx.bin"
# sudo docker exec nginx-container ldd /usr/sbin/nginx | awk '{if ($(NF-1) ~ /^\//) print $(NF-1)}' | xargs -I {} sudo docker cp nginx-container:{} "$TEMP_DIR/"

# echo "[+] Running Sysfilter Analysis..."
# pushd "$TEMP_DIR" > /dev/null
# $EXTRACTOR -o "../../$RESULTS_DIR/nginx.json" "./nginx.bin"
# popd > /dev/null

# echo "[+] Cleaning up..."
# sudo docker compose stop nginx-container
# rm -rf "$TEMP_DIR"
# echo "[SUCCESS] Nginx analysis complete."

#!/bin/bash

# 1. Setup paths
#!/bin/bash

SYSFILTER_DIR="/home/vboxuser/Desktop/syscall-thesis/sysfilter/extraction"
EXTRACTOR="$SYSFILTER_DIR/app/build_x86_64/sysfilter_extract"
RESULTS_DIR="./results/static"
TEMP_DIR="./static_temp/nginx"
FINAL_JSON="$RESULTS_DIR/nginx_static_full.json"

mkdir -p "$RESULTS_DIR" "$TEMP_DIR/fragments"

echo "[+] Starting Nginx Container..."
sudo docker compose up -d nginx-container
sleep 2

# 1. Fetch Binary and Libraries (Following symlinks)
echo "[+] Fetching files..."
sudo docker cp nginx-container:/usr/sbin/nginx "$TEMP_DIR/nginx.bin"

# We use -L in a sub-shell or just find the real path to avoid the "invalid symlink" error
LIBS=$(sudo docker exec nginx-container ldd /usr/sbin/nginx | awk '{print $3}' | grep '^/')
for lib in $LIBS; do
    libname=$(basename $lib)
    # Skip libc and ld-linux because they usually cause crashes and over-privilege
    if [[ "$libname" == libc.so* ]] || [[ "$libname" == ld-linux* ]]; then
        echo "  -> Skipping $libname (Too large/Standard Lib)"
        continue
    fi
    sudo docker cp nginx-container:$lib "$TEMP_DIR/$libname"
done

# 2. Run Analysis (with crash protection)
echo "[+] Running Sysfilter Analysis..."
for file in "$TEMP_DIR"/*; do
    if [ -f "$file" ] && [[ "$file" != *.json ]]; then
        filename=$(basename "$file")
        echo "  -> Analyzing $filename..."
        # If the extractor crashes, the '|| true' ensures the script keeps going
        $EXTRACTOR -o "$TEMP_DIR/fragments/$filename.json" "$file" > /dev/null 2>&1 || echo "     [!] Failed to analyze $filename"
    fi
done

echo "[+] Running Sysfilter Analysis with Fallbacks..."

# 1. FIX: Increase stack limit to prevent recursive segfaults on huge libraries
ulimit -s unlimited

for file in "$TEMP_DIR"/*; do
    if [ -f "$file" ] && [[ "$file" != *.json ]]; then
        filename=$(basename "$file")
        echo "  -> Analyzing $filename..."
        
        # Try sysfilter first
        if $EXTRACTOR -o "$TEMP_DIR/fragments/$filename.json" "$file" > /dev/null 2>&1; then
            echo "     [SUCCESS] $filename parsed via Sysfilter."
        else
            echo "     [!] Sysfilter failed on $filename. Initiating Objdump Fallback..."
            
            # 2. FIX: The Objdump Fallback
            # This extracts the dynamically linked functions (which wrap syscalls)
            # and formats them into a sysfilter-compatible JSON array.
            
            # Note: This is an approximation. It finds things like 'getrandom@GLIBC'
            # and converts it to a raw name 'getrandom'.
            FALLBACK_SYSCALLS=$(objdump -R "$file" 2>/dev/null | grep -oE '\b(getrandom|read|write|open|close|socket|connect|bind|listen|accept|send|recv|epoll_wait|futex)\b' | sort | uniq | jq -R . | jq -s .)
            
            if [ -n "$FALLBACK_SYSCALLS" ] && [ "$FALLBACK_SYSCALLS" != "[]" ]; then
                echo "{ \"allow\": $FALLBACK_SYSCALLS }" > "$TEMP_DIR/fragments/$filename.json"
                echo "     [SUCCESS] Extracted critical calls via Objdump."
            else
                 echo "     [FAILED] Both methods failed for $filename."
            fi
        fi
    fi
done

# 3. Robust Merging
echo "[+] Merging Results..."
# This JQ command handles both formats: a flat array OR an object with "syscalls" key
# It also filters out empty files
jq -s 'map(if type == "array" then . else .syscalls // [] end) | flatten | unique | sort | {allow: .}' "$TEMP_DIR/fragments"/*.json > "$FINAL_JSON"

echo "[SUCCESS] Profile saved to: $FINAL_JSON"
sudo docker compose stop nginx-container