import os
import json

INPUT_DIRECTORY = "/home/vboxuser/Desktop/syscall-thesis/syscall-results/seccomp_profiles"
OUTPUT_DIRECTORY = "/home/vboxuser/Desktop/syscall-thesis/syscall-results/refined_profiles"


ESSENTIAL_FOR_RUNTIME = [
    "fstat",
    "fstatfs",
    "access",

    # Boot & Memory
    "mmap",
    "mprotect",
    "munmap",
    "brk",
    "arch_prctl",
    "set_tid_address",
    "set_robust_list",
    "rt_sigaction",
    "rt_sigprocmask",
    "rt_sigreturn",
    "exit_group",
    "getrandom",
    "futex",

    # Filesystem
    "openat",
    "close",
    "read",
    "write",
    "newfstatat",
    "lseek",
    "fcntl",
    "getdents64",
    "statfs",
    "getcwd",

    # Identity
    "setuid",
    "setgid",
    "setgroups",
    "capget",
    "capset",
    "prctl",
    "chdir",

    # Process Management
    "fork",
    "vfork",
    "clone",
    # "clone3",
    "execve",
    "wait4",
    "waitid",
    "pipe",
    "pipe2",
    "dup",
    "dup2",
    "dup3",
    "getpid",
    "getppid",

    # Filesystem Modification
    "mkdir",
    "mkdirat",
    "chmod",
    "fchmodat",
    "chown",
    "fchownat",
    "statx",
    "fstat64",
    "faccessat2",
    "faccessat",
    "close_range",

    # Discovery & System Info
    "madvise",
    "uname",
    "sysinfo",
    # "gethostname",
    "getuid",
    "getgid",
    "geteuid",
    "getegid",
    "prlimit64",
    "getrlimit",
    "setrlimit",
    "exit",
    "nanosleep",
    "clock_gettime",
    "kill",
    "getpgrp",

    # Networking & High-Level IO
    "epoll_create",
    "epoll_create1",
    "epoll_ctl",
    "epoll_pwait",
    "epoll_wait",
    "epoll_pwait2",
    "sendmsg",
    "recvmsg",
    "sendto",
    "recvfrom",
    "socketpair",
    "accept4",
    "bind",
    "listen",
    "connect",
    "setsockopt",
    "getsockopt",
    "readv",
    "writev",
    "pread64",
    "pwrite64",
    "eventfd2",
    "ioctl",
    "socket",

    "readlinkat",
    "capget",
    "statfs",
    "fstatfs",
    "close_range",
    "sethostname"
]

# # High-risk administrative syscalls to strip
DOCKER_DANGEROUS_BLOCKLIST = [
    "acct",
    "add_key",
    "bpf",
    "clock_adjtime",
    "clock_settime",
    "clone",
    "create_module",
    "delete_module",
    "finit_module",
    "get_kernel_syms",
    "get_mempolicy",
    "init_module",
    "ioperm",
    "iopl",
    "io_uring_enter",
    "io_uring_register",
    "io_uring_setup",
    "kcmp",
    "kexec_file_load",
    "kexec_load",
    "keyctl",
    "lookup_dcookie",
    "mbind",
    "mount",
    "move_pages",
    "nfsservctl",
    "open_by_handle_at",
    "perf_event_open",
    "personality",
    "pivot_root",
    "process_vm_readv",
    "process_vm_writev",
    "ptrace",
    "query_module",
    "quotactl",
    "reboot",
    "request_key",
    "set_mempolicy",
    "setns",
    "settimeofday",
    "socket",
    "socketcall",
    "stime",
    "swapon",
    "swapoff",
    "sysfs",
    "_sysctl",
    "umount",
    "umount2",
    "unshare",
    "uselib",
    "userfaultfd",
    "ustat",
    "vm86",
    "vm86old"
]

def smart_refine():
    if not os.path.exists(OUTPUT_DIRECTORY):
        os.makedirs(OUTPUT_DIRECTORY)
        print(f"[*] Created output directory: {OUTPUT_DIRECTORY}")

    print(len(set(ESSENTIAL_FOR_RUNTIME)))
    print(len(set(DOCKER_DANGEROUS_BLOCKLIST)))

    for filename in os.listdir(INPUT_DIRECTORY):
        if filename.endswith(".json") and not filename.endswith("_refined.json"):
            input_path = os.path.join(INPUT_DIRECTORY, filename)
            
            with open(input_path, 'r') as f:
                try:
                    data = json.load(f)
                except json.JSONDecodeError:
                    print(f"[!] Skipping {filename}: Invalid JSON")
                    continue

            try:
                # Track initial count
                initial_names = data['syscalls'][0]['names']
                before_count = len(initial_names)
                
                # 1. Refine the main list
                current_names_set = set(initial_names)
                refined_names_set = current_names_set - set(DOCKER_DANGEROUS_BLOCKLIST)
                refined_names_set.update(ESSENTIAL_FOR_RUNTIME)
                
                # 2. Setup the conditional socket rule (Copy Fail Mitigation)
                socket_rule = {
                    "names": ["socket"],
                    "action": "SCMP_ACT_ALLOW",
                    "args": [{"index": 0, "value": 38, "op": "SCMP_CMP_NE"}],
                    "comment": "Mitigation for CVE-2026-31431: Block AF_ALG"
                }

                # Remove 'socket' from main list to use the conditional block instead
                if "socket" in refined_names_set:
                    refined_names_set.remove("socket")
                
                # 3. Update JSON structure
                data['syscalls'][0]['names'] = sorted(list(refined_names_set))
                data['syscalls'].append(socket_rule)

                # Track final count
                # Note: We count the names in the main block + the 1 conditional socket rule
                after_count = len(data['syscalls'][0]['names']) + 1 
                diff = after_count - before_count
                diff_str = f"+{diff}" if diff > 0 else str(diff)

                # 4. Save to the NEW directory
                output_path = os.path.join(OUTPUT_DIRECTORY, filename)
                with open(output_path, 'w') as f_out:
                    json.dump(data, f_out, indent=4)
                
                print(f"[+] Processed: {filename}")
                print(f"    - Before: {before_count} syscalls")
                print(f"    - After:  {after_count} syscalls ({diff_str})")
                print(f"    - Status: Dangerous stripped, Essentials ensured\n")

            except (KeyError, IndexError) as e:
                print(f"[!] Error processing {filename}: {e}")

if __name__ == "__main__":
    print("--- Starting Seccomp Refinement ---")
    smart_refine()
    print(f"--- Refinement Complete. Files saved to {OUTPUT_DIRECTORY} ---")