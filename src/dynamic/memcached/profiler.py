import os
import time
import json
import subprocess

# =========================================================
# CONFIGURATION
# =========================================================

# Path to your syscall mapping file
SYSCALL_JSON = "/home/vboxuser/Desktop/syscall-thesis/syscalls.json"

def load_syscall_map():
    try:
        with open(SYSCALL_JSON, "r") as f:
            data = json.load(f)
        # Ensure the keys are strings for easy matching with the log parser
        return {str(i): name for i, name in enumerate(data["syscalls"])}
    except Exception as e:
        print(f"[!] Error: Could not find mapping file at {SYSCALL_JSON}")
        print(f"[!] Technical details: {e}")
        return {}

SYSCALL_MAP = load_syscall_map()

# =========================================================
# SYSTEM HELPERS
# =========================================================

def resolve_syscall(syscall_id):
    """Your 'Patched' safe lookup logic."""
    return SYSCALL_MAP.get(str(syscall_id), f"unknown_{syscall_id}")

# =========================================================
# LOG PARSER (THE FILTER)
# =========================================================

def build_whitelist(booting_t, shutdown_t):
    # Ensure paths are correct
    path = "./audit"
    if not os.path.exists(path):
        print(f"[!] Error: {path} directory not found. Did you copy the logs?")
        return

    files = os.listdir(path)
    log_num = len(files)

    booting_list = []
    running_list = []
    shutdown_list = []

    time_pts = []
    call_per_second = []

    cur_t = int(booting_t)
    cur_call_set = []

    print(f"[DEBUG] Processing {log_num} logs for Memcached profiling...")
    print(f"[DEBUG] Window: {booting_t} to {shutdown_t}")

    # Process logs from oldest (audit.log.N) to newest (audit.log)
    for i in range(log_num - 1, -1, -1):
        filename = f'./audit/audit.log.{i}' if i != 0 else './audit/audit.log'
        if not os.path.exists(filename):
            continue
            
        print(f"[DEBUG] Reading {filename}...")
        with open(filename, 'r', errors='ignore') as f:
            for line in f:
                if "type=SECCOMP" in line:
                    try:
                        # Extract Timestamp
                        audit_t = float(line[line.find('msg=audit(')+10:line.find(':')])
                        
                        # Extract Syscall ID
                        cur_call = line[line.find("syscall="):].split()[0][8:]
                        cur_call = "".join(filter(str.isdigit, cur_call))

                        # 1. Filter by time window
                        if audit_t < booting_t:
                            continue

                        # 2. Handle Shutdown Phase
                        if audit_t >= shutdown_t:
                            if cur_call not in shutdown_list:
                                shutdown_list.append(cur_call)
                            continue

                        # 3. Snapshotting for Phase Detection
                        if int(audit_t) > cur_t:
                            time_pts.append(cur_t)
                            call_per_second.append(cur_call_set)
                            cur_t = int(audit_t)
                            cur_call_set = []

                        if cur_call not in cur_call_set:
                            cur_call_set.append(cur_call)
                            # Verbose print for every new syscall found
                            print(f"[FOUND] SECCOMP Syscall: {cur_call} at {audit_t}")

                    except Exception as e:
                        continue

    # Final wrap up for the snapshot list
    time_pts.append(cur_t)
    call_per_second.append(cur_call_set)

    # Phase Detection Heuristic (finding the 'stable' running state)
    running_pt_index = -1
    for i in range(1, len(call_per_second) - 2):
        # Your logic: If syscall sets match for 3 consecutive seconds and unique count < 8
        if (set(call_per_second[i-1]) == set(call_per_second[i]) and 
            set(call_per_second[i]) == set(call_per_second[i+1]) and
            set(call_per_second[i]) == set(call_per_second[i+2]) and
            len(list(set(call_per_second[i]))) < 8):
            running_pt_index = i
            print(f"[DEBUG] Stable 'Running' phase detected at index {i}")
            break

    # If heuristic fails, split half-way to ensure we get data
    if running_pt_index == -1:
        running_pt_index = len(call_per_second) // 2
        print(f"[!] Warning: Stable phase not found. Defaulting split to index {running_pt_index}")

    # Build final sets
    for i in range(0, running_pt_index):
        booting_list = set(list(booting_list) + call_per_second[i])

    for i in range(running_pt_index, len(call_per_second)):
        running_list = set(list(running_list) + call_per_second[i])

    # --- SAVE TO FILES ---
    os.makedirs("./results", exist_ok=True)
    
    def save_profile(name, id_list):
        with open(f"./results/{name}", 'w+') as f:
            for item in id_list:
                # Convert item to string because SYSCALL_MAP keys are strings
                item_str = str(item)
                syscall_name = SYSCALL_MAP.get(item_str)
                
                if syscall_name:
                    f.write(syscall_name + '\n')
                else:
                    # If it's truly not in your JSON, then save the number
                    f.write(f"unknown_{item}\n")
                    print(f"[!] Warning: Syscall ID {item} not found in {SYSCALL_JSON}")
                    
        print(f"[+] Saved {len(id_list)} syscalls to ./results/{name}")

    save_profile("booting", booting_list)
    save_profile("running", running_list)
    save_profile("shutdown", shutdown_list)

# =========================================================
# MAIN EXECUTION FLOW
# =========================================================


def main():
    # 1. Start Docker
    print("[+] Starting Docker Container for Memcached")
    os.system("sudo docker compose up -d")
    
    # 2. The "Booting" Windo          traceback.print_exc()w
    # We give it a full minute to settle. This ensures 'booting' 
    # captures all the heavy initialization.
    print("[+] Waiting 60 seconds for services to settle (Phase: BOOTING)...")
    time.sleep(60)
    
    # 3. Start the "Running" Window
    start_time = time.time()
    
    print("\n" + "!"*50)
    print("  PROFILING STARTED (Phase: RUNNING).")
    print("  Perform your web actions (refresh/browse) now.")
    print("  When finished, press CTRL+C to stop and save.")
    print("!"*50 + "\n")

    try:
        while True:
            time.sleep(1)
            
    except KeyboardInterrupt:
        end_time = time.time()
        print("\n[+] Stopping profiling and shutting down...")
        
        # 4. Stop containers to finalize logs
        os.system("sudo docker compose down")

        # 5. Transfer logs to local directory
        print("[+] Copying audit logs for analysis...")
        if not os.path.exists('./audit'):
            os.system('mkdir audit')
        
        # Use sudo for CP because /var/log/audit is root-protected
        os.system('sudo cp /var/log/audit/audit* ./audit/')
        os.system('sudo chmod -R 777 ./audit')
        
        # 6. Process logs using your algorithm
        try:
            build_whitelist(start_time, end_time)
            print(f"[+] Success! Results generated in ./results/")
        except Exception as e:
            print(f"[!] Error during log processing: {e}")

        # 7. Final Cleanup: Delete the audit directory and its content
        #print("[+] Cleaning up temporary audit directory...")
        #os.system('rm -rf ./audit')
        
        print("[+] Done. System is clean for the next run.")

if __name__ == "__main__":
    main()
