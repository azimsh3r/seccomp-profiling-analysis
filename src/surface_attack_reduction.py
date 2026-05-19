import json
import re
import subprocess
from pathlib import Path


# =========================
# CONFIG (EDIT HERE)
# =========================
PROFILE_DIR = "/home/vboxuser/Desktop/syscall-thesis/syscall-results/refined_profiles"
USE_AUSYSCALL = True
FALLBACK_KERNEL_FILE = "./kernel_syscalls.txt"


# =========================
# KERNEL SYSCALL EXTRACTION
# =========================
def get_kernel_syscalls():
    """
    Tries multiple methods:
    1. ausyscall --dump (best)
    2. /usr/include/asm/unistd_64.h fallback
    3. static file fallback
    """

    # --- Method 1: ausyscall ---
    if USE_AUSYSCALL:
        try:
            output = subprocess.check_output(
                ["ausyscall", "--dump"],
                text=True
            )
            syscalls = set()

            for line in output.splitlines():
                parts = line.strip().split()
                if len(parts) >= 2:
                    syscalls.add(parts[1])

            if syscalls:
                return syscalls

        except Exception:
            pass

    # --- Method 2: kernel headers ---
    try:
        with open("/usr/include/asm/unistd_64.h", "r") as f:
            syscalls = set()

            for line in f:
                match = re.findall(r"__NR_(\w+)", line)
                for m in match:
                    syscalls.add(m)

            if syscalls:
                return syscalls
    except Exception:
        pass

    # --- Method 3: fallback file ---
    try:
        with open(FALLBACK_KERNEL_FILE, "r") as f:
            return {line.strip() for line in f if line.strip()}
    except Exception:
        pass

    raise RuntimeError("Failed to load kernel syscall list")


# =========================
# SEC COMP PARSING
# =========================
def extract_allowed(profile_path):
    with open(profile_path, "r") as f:
        data = json.load(f)

    allowed = set()

    for rule in data.get("syscalls", []):
        if "ALLOW" in rule.get("action", ""):
            for name in rule.get("names", []):
                allowed.add(name)

    return allowed


# =========================
# ANALYSIS
# =========================
def analyze():
    kernel_syscalls = get_kernel_syscalls()
    total_kernel = len(kernel_syscalls)

    print("=" * 60)
    print(" Surface Attack Reduction Analysis")
    print("=" * 60)
    print(f"Kernel syscalls detected: {total_kernel}\n")

    profiles = sorted(Path(PROFILE_DIR).glob("*.json"))

    if not profiles:
        print("[ERROR] No profiles found")
        return

    for profile in profiles:
        allowed = extract_allowed(profile)

        blocked = kernel_syscalls - allowed

        reduction = (len(blocked) / total_kernel) * 100 if total_kernel else 0

        print("-" * 60)
        print(f"Profile: {profile.name}")
        print(f"Allowed syscalls : {len(allowed)}")
        print(f"Blocked syscalls : {len(blocked)}")
        print(f"Reduction        : {reduction:.2f}%")

    print("=" * 60)


if __name__ == "__main__":
    analyze()