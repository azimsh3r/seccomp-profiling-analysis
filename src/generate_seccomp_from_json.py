import json
import os
import subprocess

# Paths
BASE_DIR = "/home/vboxuser/Desktop/syscall-thesis/syscall-results"
INPUT_FILE = os.path.join(BASE_DIR, "unified_evaluation_data.json")
OUTPUT_DIR = os.path.join(BASE_DIR, "seccomp_profiles")

# Create output directory if it doesn't exist
os.makedirs(OUTPUT_DIR, exist_ok=True)

def get_name_map():
    """Creates a mapping of {number: name} using ausyscall."""
    mapping = {}
    try:
        output = subprocess.check_output(['ausyscall', 'x86_64', '--dump']).decode('utf-8')
        for line in output.splitlines():
            parts = line.split()
            if len(parts) == 2 and parts[0].isdigit():
                mapping[int(parts[0])] = parts[1].strip()
    except Exception as e:
        print(f"Error building name map: {e}")
    return mapping

def create_docker_profile(syscall_names):
    """Wraps syscall names into the official Docker Seccomp JSON structure."""
    return {
        "defaultAction": "SCMP_ACT_ERRNO",
        "architectures": [
            "SCMP_ARCH_X86_64",
            "SCMP_ARCH_X86",
            "SCMP_ARCH_X32"
        ],
        "syscalls": [
            {
                "names": sorted(syscall_names),
                "action": "SCMP_ACT_ALLOW",
                "args": [],
                "comment": "",
                "includes": {},
                "excludes": {}
            }
        ]
    }

def main():
    if not os.path.exists(INPUT_FILE):
        print(f"Error: {INPUT_FILE} not found.")
        return

    print("[+] Loading unified data...")
    with open(INPUT_FILE, 'r') as f:
        data = json.load(f)

    name_map = get_name_map()
    
    for service, profiles in data.items():
        for method, syscall_numbers in profiles.items():
            # Convert numbers to names
            names = []
            for num in syscall_numbers:
                if num in name_map:
                    names.append(name_map[num])
                else:
                    print(f"[-] Warning: No name found for syscall {num} in {service}-{method}")
            
            # Generate the Docker-formatted dictionary
            seccomp_json = create_docker_profile(names)
            
            # Save to file
            filename = f"{service}_{method}.json"
            filepath = os.path.join(OUTPUT_DIR, filename)
            
            with open(filepath, 'w') as f:
                json.dump(seccomp_json, f, indent=4)
            
            print(f"[SUCCESS] Generated: {filename} ({len(names)} syscalls)")

if __name__ == "__main__":
    main()