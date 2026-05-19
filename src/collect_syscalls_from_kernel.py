import subprocess
import json
from datetime import datetime


def get_syscalls():
    """
    Extract syscall list using 'ausyscall --dump'
    Returns a sorted list of syscall names.
    """
    try:
        result = subprocess.run(
            ["ausyscall", "--dump"],
            capture_output=True,
            text=True,
            check=True
        )
    except FileNotFoundError:
        raise RuntimeError("ausyscall not found. Install auditd package first.")
    except subprocess.CalledProcessError as e:
        raise RuntimeError(f"Failed to run ausyscall: {e.stderr}")

    syscalls = set()

    for line in result.stdout.splitlines():
        parts = line.strip().split()
        if len(parts) >= 2:
            syscall_name = parts[1]
            syscalls.add(syscall_name)

    return sorted(syscalls)


def save_to_json(syscalls, output_file="syscalls.json"):
    data = {
        "kernel_version": subprocess.getoutput("uname -r"),
        "generated_at": datetime.utcnow().isoformat() + "Z",
        "syscall_count": len(syscalls),
        "syscalls": syscalls
    }

    with open(output_file, "w") as f:
        json.dump(data, f, indent=2)

    print(f"[OK] Saved {len(syscalls)} syscalls to {output_file}")


if __name__ == "__main__":
    syscalls = get_syscalls()
    save_to_json(syscalls)

