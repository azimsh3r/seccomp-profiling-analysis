#!/bin/bash
# --- CONFIGURATION ---
BASE_DIR=$(pwd)
TARGET_BIN="$1"

if [ -z "$TARGET_BIN" ]; then
    echo "Usage: $0 <path_to_binary_to_secure>"
    exit 1
fi

MOD_DIR="$BASE_DIR/modified_binaries"

# 1. Update the environment variable for the current shell
export LD_LIBRARY_PATH="$MOD_DIR:$LD_LIBRARY_PATH"

# 2. Define a prefix for commands that need sudo (like Nginx)
# Sudo resets environment variables, so we must re-pass LD_LIBRARY_PATH explicitly
SUDO_ENV="sudo LD_LIBRARY_PATH=$MOD_DIR"

export PATH=$BASE_DIR/Sourcealyzer/llvm10/build/bin:$PATH

echo "--- [PHASE 1] HYBRID PROFILING ---"
python3 $BASE_DIR/Binalyzer/syscalls.py "$TARGET_BIN"

echo "--- [PHASE 2] BINARY PATCHING ---"
MODIFIED_BIN="modified_binaries/$(basename $TARGET_BIN)_modified"

if [ -f "$MODIFIED_BIN" ]; then
    echo "[+] Found modified binary. Ensuring permissions and local library links..."
    chmod +x "$MODIFIED_BIN"
    
    # FIX: Copy the libraries from their ACTUAL verified locations
    cp "$BASE_DIR/Binalyzer/libsandboxing.so" "$BASE_DIR/modified_binaries/" 2>/dev/null
    cp "/lib/x86_64-linux-gnu/libseccomp.so.2" "$BASE_DIR/modified_binaries/" 2>/dev/null
    
    # We use RPATH . to tell the binary to look in its own directory first
    if command -v patchelf >/dev/null; then
        patchelf --set-rpath '$ORIGIN' "$MODIFIED_BIN"
    fi
    
    echo "[+] Finalizing injection with rewrite.sh..."
    # The policy file naming issue: linking the expected name
    POLICY_NAME="policy_$(echo $BASE_DIR/$MODIFIED_BIN | sed 's/\//_/g').json"
    ln -sf "$BASE_DIR/cached_results/policy__$(basename $TARGET_BIN).json" "$BASE_DIR/cached_results/$POLICY_NAME"

    cd $BASE_DIR/ChestnutPatcher && bash rewrite.sh "$BASE_DIR/$MODIFIED_BIN"
    cd $BASE_DIR
else
    echo "[ERROR] Static analysis did not produce a modified binary."
    exit 1
fi

echo "--- [PHASE 3] LIVE TESTING ---"
echo "[+] Launching protected binary..."
# Navigate into the folder so the binary finds the .so files in its current directory
cd "$BASE_DIR/modified_binaries"
export LD_LIBRARY_PATH=".:$LD_LIBRARY_PATH"

./$(basename "$MODIFIED_BIN")
TEST_EXIT_CODE=$?

cd "$BASE_DIR"

echo "--- [PHASE 4] VERIFICATION & AUDIT ---"
echo "--------------------------------------------------------------"
if [ -f "$MODIFIED_BIN" ]; then
    echo "[+] Checking for Chestnut Security Manifest:"
    # Use objdump -h to find the section regardless of note flags
    if objdump -h "$MODIFIED_BIN" | grep -q ".note.syscalls"; then
        echo "    [PASS] Found .note.syscalls section."
    else
        echo "    [FAIL] .note.syscalls section not found. Checking raw note..."
        readelf -n "$MODIFIED_BIN" | grep -q "IAIK" && echo "    [PARTIAL] Found IAIK note but section rename failed."
    fi

    echo "[+] Checking for Sandbox Library Hook:"
    # Run ldd from within the directory to ensure it resolves local paths correctly
    cd "$BASE_DIR/modified_binaries"
    LD_LIBRARY_PATH="." ldd $(basename "$MODIFIED_BIN") | grep -q "libsandboxing" && echo "    [PASS] libsandboxing linked." || echo "    [FAIL] Linkage missing."
    cd "$BASE_DIR"
fi
echo "--------------------------------------------------------------"