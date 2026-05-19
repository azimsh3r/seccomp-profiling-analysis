import json
import os
import sys

def consolidate_policy(app_name):
    # Mapping app names to their expected static JSON filename format
    # Adjust 'replace' logic to match how your Binalyzer names files
    static_filename = f"policy_{app_name.replace('/', '_')}.json"
    static_json = os.path.abspath("/home/vboxuser/Desktop/syscall-thesis/Chestnut/cached_results/policy__usr_sbin_named_save.json")
    dynamic_log = os.path.abspath("/home/vboxuser/Desktop/syscall-thesis/Chestnut/experiment_logs/bind9_dynamic.log")
    final_output = f"experiment_logs/{app_name}_hybrid_final.log"

    all_syscalls = set()

    # 1. Load Static Results
    if os.path.exists(static_json):
        try:
            with open(static_json, 'r') as f:
                data = json.load(f)
                # Handle list of dicts or list of ints
                source = data.get('syscalls', [])
                for item in source:
                    all_syscalls.add(int(item['id'] if isinstance(item, dict) else item))
            print(f"[+] Loaded {len(all_syscalls)} syscalls from Static Analysis.")
        except Exception as e:
            print(f"[!] Static Load Error: {e}")

    # 2. Load Dynamic Results
    if os.path.exists(dynamic_log):
        try:
            with open(dynamic_log, 'r') as f:
                dyn_ids = {int(x) for x in f.read().split() if x.strip().isdigit()}
                all_syscalls.update(dyn_ids)
            print(f"[+] Added {len(dyn_ids)} syscalls from Dynamic Stress Test.")
        except Exception as e:
            print(f"[!] Dynamic Load Error: {e}")

    # 3. Save Final Sorted Deduplicated Policy
    sorted_policy = sorted(list(all_syscalls))
    with open(final_output, 'w') as f:
        f.write(" ".join(map(str, sorted_policy)))
    
    print("-" * 40)
    print(f"[RESULT] {app_name.upper()} Total Hybrid Syscalls: {len(sorted_policy)}")
    print(f"[FILE] Final policy saved to: {final_output}")

if __name__ == "__main__":
    if len(sys.argv) > 1:
        consolidate_policy(sys.argv[1])
    else:
        print("Usage: python3 merge_policy.py [app_name]")