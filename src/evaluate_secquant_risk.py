import os
import json
import glob
import pandas as pd

# --- Configuration ---
WEIGHTS_FILE = 'syscalls_weights.csv'
PROFILES_DIR = 'refined_profiles'
OUTPUT_FILE = 'profile_risk_evaluation.csv'

def load_weights(filepath):
    """Loads the syscall weights from the CSV into a dictionary."""
    weights = {}
    try:
        df = pd.read_csv(filepath)
        # Normalize column names in case of whitespace
        df.columns = df.columns.str.strip()
        for _, row in df.iterrows():
            weights[row['system_call'].strip()] = float(row['weight'])
    except Exception as e:
        print(f"Error reading {filepath}: {e}")
    return weights

def evaluate_profiles(weights_dict):
    """Parses seccomp JSON profiles and calculates the cumulative risk score."""
    results = []
    search_pattern = os.path.join(PROFILES_DIR, '*.json')
    profile_files = glob.glob(search_pattern)

    if not profile_files:
        print(f"No profiles found matching: {search_pattern}")
        return results

    for filepath in profile_files:
        filename = os.path.basename(filepath)
        profile_name = filename.replace('.json', '')

        try:
            with open(filepath, 'r') as f:
                profile_data = json.load(f)

            allowed_syscalls = []
            
            # Navigate standard Seccomp profile structure to find ALLOWED syscalls
            if 'syscalls' in profile_data:
                for rule in profile_data['syscalls']:
                    if rule.get('action') == 'SCMP_ACT_ALLOW':
                        allowed_syscalls.extend(rule.get('names', []))

            # Deduplicate syscalls to prevent double counting
            allowed_syscalls = list(set(allowed_syscalls))

            # Calculate Risk Score
            total_risk_score = 0.0
            unmapped_count = 0

            for syscall in allowed_syscalls:
                if syscall in weights_dict:
                    total_risk_score += weights_dict[syscall]
                else:
                    # If a syscall isn't in the paper's table, we track it
                    unmapped_count += 1

            results.append({
                'Profile Name': profile_name,
                'Allowed Syscalls': len(allowed_syscalls),
                'Cumulative Risk Score': round(total_risk_score, 4),
                'Unmapped Syscalls': unmapped_count
            })

        except Exception as e:
            print(f"Error processing {filename}: {e}")

    return results

def main():
    print("1. Loading syscall risk weights...")
    weights = load_weights(WEIGHTS_FILE)
    if not weights:
        print("Failed to load weights. Please check your CSV file.")
        return
    print(f" -> Successfully loaded {len(weights)} syscall weights.\n")

    print(f"2. Evaluating profiles in '{PROFILES_DIR}/'...")
    results = evaluate_profiles(weights)

    if results:
        # Convert to DataFrame for easy saving and sorting
        df_results = pd.DataFrame(results)
        
        # Sort by Cumulative Risk Score (Ascending: safest profiles at the top)
        df_results = df_results.sort_values(by='Cumulative Risk Score', ascending=True)
        
        # Save to CSV
        df_results.to_csv(OUTPUT_FILE, index=False)
        print(f"\n3. Evaluation Complete! Results saved to '{OUTPUT_FILE}'\n")
        
        # Print a preview in the terminal
        print("--- Top 5 Safest Profiles ---")
        print(df_results.head().to_string(index=False))
    else:
        print("No results generated.")

if __name__ == "__main__":
    main()