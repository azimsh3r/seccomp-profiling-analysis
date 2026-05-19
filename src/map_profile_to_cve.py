import json
import os
import pandas as pd

# Path configuration
PROFILES_DIR = "/home/vboxuser/Desktop/syscall-thesis/syscall-results/refined_profiles"
MAPPING_FILE = "/home/vboxuser/Desktop/syscall-thesis/syscall-results/seccomp_profiles/cve_2_syscall_mapping.xlsx"
OUTPUT_CSV = "Detailed_CVE_Mitigation_Table_After_Docker_Default_final2.csv"

def generate_mitigation_table():
    try:
        df_mapping = pd.read_excel(MAPPING_FILE)
        print(f"[+] Total CVE mapping entries in dataset: {len(df_mapping)}")
        sys_col = 'System Call(s)'
        cve_col = 'Associated CVE Examples'
    except Exception as e:
        print(f"[!] Error loading Excel file: {e}")
        return

    all_results = []
    files = [f for f in os.listdir(PROFILES_DIR) if not f.endswith("_refined.json") and f.endswith(".json")]
    
    for filename in sorted(files):
        file_path = os.path.join(PROFILES_DIR, filename)
        profile_label = filename.replace("_refined.json", "")
        
        with open(file_path, 'r') as f:
            profile_data = json.load(f)
        
        # Extract allowed syscalls from the first block
        try:
            allowed_syscalls = set(profile_data['syscalls'][0]['names'])
        except (KeyError, IndexError):
            continue

        # --- 1. SPECIAL CHECK: Copy Fail (CVE-2026-31431) ---
        # Logic: Check if there is a 'socket' rule that specifically blocks AF_ALG (38)
        copy_fail_mitigated = False
        for rule in profile_data.get('syscalls', []):
            if "socket" in rule.get('names', []):
                args = rule.get('args', [])
                for arg in args:
                    # Check for the NE (Not Equal) 38 condition we built
                    if arg.get('index') == 0 and arg.get('value') == 38 and arg.get('op') == "SCMP_CMP_NE":
                        copy_fail_mitigated = True
                        break
        
        if copy_fail_mitigated:
            all_results.append({
                "Profile": profile_label,
                "Blocked Syscall(s)": "socket (AF_ALG filtered)",
                "Mitigated CVE(s)": "CVE-2026-31431 (Copy Fail)"
            })

        # --- 2. STANDARD CHECK: Blocklist Mitigation ---
        for _, row in df_mapping.iterrows():
            raw_sys_str = str(row[sys_col])
            
            # Skip manual socket check here if we already handled it via the special rule
            if "socket" in raw_sys_str and "2026-31431" in str(row[cve_col]):
                continue

            required_syscalls = [s.strip() for s in raw_sys_str.replace(',', ' ').split()]
            is_mitigated = not any(s in allowed_syscalls for s in required_syscalls)

            if is_mitigated:
                all_results.append({
                    "Profile": profile_label,
                    "Blocked Syscall(s)": raw_sys_str,
                    "Mitigated CVE(s)": row[cve_col]
                })

    # 4. Save and Summary
    df_results = pd.DataFrame(all_results)
    df_results.to_csv(OUTPUT_CSV, index=False)
    print(f"[+] Detailed table saved to: {OUTPUT_CSV}")
    
    if not df_results.empty:
        summary = df_results.groupby("Profile").size().reset_index(name="Total CVEs Mitigated")
        print("\n--- Summary of Mitigation Results ---")
        print(summary.to_string(index=False))

if __name__ == '__main__':
    generate_mitigation_table()