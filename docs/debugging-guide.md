# Hands-On Linux Kernel Debugging & Learning Guide

This guide walks you through **learning Linux kernel internals by live debugging** using:
- **QEMU (`cortex-a53`) + `gdb-multiarch`** on your Ubuntu PC for safe, instant source-level stepping (including early boot).
- **On-target runtime tools** (`dynamic_debug`, `ftrace`, `kprobe_events`, Magic SysRq, `addr2line`) on both QEMU and physical **BeaglePlay**.
- **Live KGDB + KDB over UART** (`scripts/kgdb-mux.py` + `scripts/run-gdb-board.sh`) on physical BeaglePlay with zero extra hardware.
- **Hardware JTAG** (SEGGER J-Link + OpenOCD) notes and safety requirements for early-boot / U-Boot hardware debugging.

> **Path convention:** Run host commands from the root of your `linux-kernel-deep-dive` repository. Replace `/path/to/linux-kernel-deep-dive` with the absolute path to your local clone where needed (such as GDB's `lx-symbols`).

---

## 1. Quick Start: Boot QEMU & Attach GDB

Open **two terminals** in your `linux-kernel-deep-dive` directory:

### Terminal 1 — Start QEMU paused, waiting for GDB
```bash
./scripts/run-qemu.sh --debug
```
QEMU freezes the ARM64 CPU at reset and listens on `localhost:1234`.

### Terminal 2 — Attach `gdb-multiarch` with `vmlinux` symbols
```bash
./scripts/run-gdb.sh
```

Inside GDB, try your very first kernel breakpoint:
```gdb
(gdb) hbreak start_kernel
(gdb) continue
```
GDB pauses right at `start_kernel()` in `init/main.c` — the C entry point of the Linux kernel!

> **Tip:** Why `hbreak` (hardware breakpoint) instead of `break` before boot? Early in boot, before the MMU and kernel mappings are finalized, hardware breakpoints (`hbreak`) reliably catch `start_kernel`. Once the kernel is running, regular `break` works too.

---

## 2. Essential GDB Commands for Kernel Learning

| Command | What It Does |
|---|---|
| `hbreak <func>` / `b <file>:<line>` | Set a breakpoint (e.g., `b init/main.c:900` or `b __arm64_sys_getpid`) |
| `delete` / `info breakpoints` | Delete or list active breakpoints |
| `c` | Continue execution |
| `n` / `s` | Step over (`next`) / step into (`step`) C lines |
| `si` | Step one ARM64 assembly instruction |
| `bt` / `where` | Show full kernel call stack (backtrace) |
| `list` | Show surrounding kernel C source code |
| `info args` / `info locals` | Display current function arguments and local variables |
| `p <expr>` | Print kernel variable or struct (e.g., `p init_uts_ns.name`) |
| `p/x $sp`, `info registers` | Inspect ARM64 CPU registers (`x0`–`x30`, `sp`, `pc`, `cpsr`) |
| `lx-dmesg` | Dump the kernel ring buffer (`dmesg`) directly from GDB |
| `lx-ps` | List all kernel tasks/processes (`struct task_struct`) |
| `lx-lsmod` | List currently loaded kernel modules |
| `lx-cmdline` | Show the kernel boot command line |
| `lx-symbols [dir]` | Reload debug symbols for loaded `.ko` modules |
| `detach` | Detach GDB cleanly and let the target continue running |

---

## 3. Guided Learning Exercises (QEMU + GDB)

### Exercise 1: Trace the Kernel Boot Sequence (`init/main.c`)
1. Start QEMU with `--debug` and attach GDB.
2. Run:
   ```gdb
   hbreak start_kernel
   c
   ```
3. Step through `start_kernel()` with `n` and watch the order of subsystem initialization:
   - `setup_arch()` — Device Tree parsing, CPU & early memory setup
   - `mm_core_init()` — Buddy allocator & slab allocator initialization
   - `sched_init()` — Scheduler runqueues & idle task
   - `init_IRQ()` & `time_init()` — GIC interrupt controller & ARM generic timer
   - `rest_init()` — Spawns PID 1 (`kernel_init` -> `/init`) and PID 2 (`kthreadd`)
4. Inspect the kernel banner and version struct live:
   ```gdb
   p linux_banner
   p init_uts_ns.name
   ```

### Exercise 2: Inspect Processes & `struct task_struct`
1. Continue boot (`c`) until you see the BusyBox shell prompt in Terminal 1.
2. Press `Ctrl-C` in GDB (Terminal 2) to pause the running kernel.
3. Run:
   ```gdb
   lx-ps
   p $lx_current()->comm
   p $lx_current()->pid
   ```
4. Read `include/linux/sched.h` to match the fields of `struct task_struct` with what you see live in GDB.

### Exercise 3: Trace a System Call from User Space into the Kernel
1. While QEMU is booted to the shell, pause GDB (`Ctrl-C`) and set a breakpoint on a syscall:
   ```gdb
   b __arm64_sys_write
   c
   ```
2. In Terminal 1 (QEMU shell), type `echo hi` and hit Enter.
3. GDB breaks immediately. Inspect the call stack (`bt`) to see the full ARM64 exception path:
   `el0_svc` -> `do_el0_svc` -> `invoke_syscall` -> `__arm64_sys_write` -> `ksys_write` -> `vfs_write`.
4. Delete the breakpoint (`delete`) and continue (`c`).

### Exercise 4: Debug Our Out-of-Tree Module (`hello_debug.ko`)
1. Inside the QEMU shell (Terminal 1), load the sample module:
   ```sh
   insmod /root/modules/hello_debug.ko
   cat /proc/hello_debug
   ```
2. Pause GDB (`Ctrl-C` in Terminal 2) and tell GDB where to find module `.ko` symbols:
   ```gdb
   lx-symbols /path/to/linux-kernel-deep-dive/modules/hello_debug
   lx-lsmod
   b hello_proc_read
   b hello_proc_write
   c
   ```
3. Back in Terminal 1 (QEMU shell), trigger both functions:
   ```sh
   echo "learning linux!" > /proc/hello_debug
   cat /proc/hello_debug
   ```
4. GDB stops inside `hello_proc_write()` and `hello_proc_read()` in `modules/hello_debug/hello_debug.c`. Inspect live state:
   ```gdb
   p g_state
   p greeting
   n
   ```

---

## 4. On-Target Runtime Debugging (QEMU & Physical BeaglePlay)

### Choosing an On-Hardware Debugging Method

All three software/UART debugging tiers below are **already enabled** in [`kernel/beagleplay-debug.config`](../kernel/beagleplay-debug.config) and work over your existing UART + NFS setup with no extra hardware. Hardware JTAG is optional for early-boot or U-Boot debugging.

| Capability | 1. Runtime (`ftrace` + `dynamic_debug` + SysRq) | 2. Kprobes (`kprobe_events`) | 3. KGDB + KDB (over UART) | 4. Hardware JTAG (Optional) |
|---|---|---|---|---|
| **What it feels like** | Live flight recorder & toggleable `printk` | Live spy logging function args & return values | Full interactive GDB (`break`, `next`, `print struct`) on real hardware | Full hardware debugger including U-Boot & early boot |
| **Pauses the board?** | No (runs live) | No (runs live) | Yes (freezes all 4 Cortex-A53 cores while stopped) | Yes (hardware halt) |
| **See C source & struct fields?** | No (function names, call tree, timing, logs) | Partial (registers/args via `$arg1..$arg8` or offsets) | Yes (full C source & struct fields via `build/kernel/vmlinux`) | Yes (full C source & struct fields via `vmlinux`) |
| **Safe with NFS root & hardware timing?** | 100% safe | 100% safe | Mostly safe — keep pauses short so NFS/timers don't stall | Same pause caveat for NFS once Linux is running |
| **Speed / Overhead** | Instant | Instant | Slower (runs over 115200-baud UART) | Fast (hardware JTAG clock) |
| **Debugs early boot (before UART init)?** | Partial (`earlycon` logs) | No | No (requires `ttyS2` initialized) | Yes |

> **Why kernel developers reach for Runtime Tracing + Kprobes first:** They never freeze the CPUs, never disrupt NFS or real-time hardware timers, and answer *"what ran, with what arguments, in what order, and how long did it take?"* in seconds. Use **KGDB** when you truly want to single-step C code and inspect full structs on real hardware.

---

### Step 0: Load the Sample Module (for the Labs Below)

On BeaglePlay (or inside QEMU):
```sh
insmod /root/modules/hello_debug.ko
cat /proc/hello_debug
echo "hi beagleplay" > /proc/hello_debug
```

---

### Lab A: `dynamic_debug` — Turn `pr_debug()` On/Off at Runtime

In [`modules/hello_debug/hello_debug.c`](../modules/hello_debug/hello_debug.c), `hello_proc_read()` contains a `pr_debug()` statement that is compiled in (`CONFIG_DYNAMIC_DEBUG=y`) but silent by default until enabled via `/sys/kernel/debug/dynamic_debug/control`:

```sh
# 1. Inspect the registered pr_debug() call site in hello_debug
grep hello_debug /sys/kernel/debug/dynamic_debug/control

# 2. Enable it (+p = print, +fl = include function name & line number)
echo 'module hello_debug +pfl' > /sys/kernel/debug/dynamic_debug/control

# 3. Trigger hello_proc_read() and check the kernel log
cat /proc/hello_debug
dmesg | tail -n 5

# 4. Turn it back off
echo 'module hello_debug -pfl' > /sys/kernel/debug/dynamic_debug/control
```

> **Tips:**
> - Run `echo 8 > /proc/sys/kernel/printk` if you also want `pr_debug()` messages printed live to the UART console rather than only buffered in `dmesg`.
> - You can inspect real BeaglePlay drivers the exact same way — for example: `grep cpsw /sys/kernel/debug/dynamic_debug/control | head`.

---

### Lab B: `ftrace` (`function_graph`) — Live Call Tree & Microsecond Timing

`function_graph` records an indented C call tree with microsecond durations for every function called inside your target functions:

```sh
cd /sys/kernel/debug/tracing

# Reset & select the function_graph tracer
echo 0 > tracing_on
echo > trace
echo function_graph > current_tracer

# Filter to our module's proc handlers (traces them AND everything they call)
echo 'hello_proc_*' > set_graph_function

# Start recording, trigger read + write, stop recording
echo 1 > tracing_on
cat /proc/hello_debug
echo "traced!" > /proc/hello_debug
echo 0 > tracing_on

# View the indented C call tree with timings
cat trace
```

When finished, clean up the tracer:
```sh
echo > set_graph_function
echo nop > current_tracer
```

> **Tips:**
> - `set_graph_function` traces matching functions **and** all nested callees beneath them (ideal for `function_graph`). By contrast, `set_ftrace_filter` restricts tracing strictly to matching functions themselves.
> - Try tracing a real BeaglePlay hardware driver too — run `grep cpsw available_filter_functions | head` to list BeaglePlay's TI CPSW Ethernet driver functions.

---

### Lab C: `kprobe_events` — Dynamic Function Arguments & Return Values

With `CONFIG_KPROBES=y`, `CONFIG_KRETPROBES=y`, and `CONFIG_KPROBE_EVENTS=y`, you can attach probes to almost any kernel or module function at runtime to capture **arguments and return values** without editing code, recompiling, or pausing the CPUs.

#### Example 1: Trace Every File Opened on BeaglePlay (`do_sys_openat2`)
```sh
cd /sys/kernel/debug/tracing

# Clear previous trace & probes
echo 0 > tracing_on
echo > trace
echo > kprobe_events

# Entry probe: capture dfd ($arg1) and user-space filename string (+0($arg2):ustring)
echo 'p:open_in do_sys_openat2 dfd=$arg1:s32 file=+0($arg2):ustring' > kprobe_events

# Return probe: capture returned file descriptor (or negative errno)
echo 'r:open_out do_sys_openat2 ret=$retval:s64' >> kprobe_events

# Enable both kprobe events & start tracing
echo 1 > events/kprobes/enable
echo 1 > tracing_on

# Trigger some file opens
cat /proc/version > /dev/null
ls /root/modules > /dev/null

# Stop tracing and view captured arguments & return values
echo 0 > tracing_on
cat trace
```

#### Example 2: Probe `hello_debug.ko` (`hello_proc_write`)
```sh
insmod /root/modules/hello_debug.ko
cd /sys/kernel/debug/tracing

echo 0 > events/kprobes/enable
echo > kprobe_events
echo > trace

# Capture byte count ($arg3), user-space string (+0($arg2):ustring), and return value
echo 'p:hw_in hello_debug:hello_proc_write count=$arg3:u64 msg=+0($arg2):ustring' > kprobe_events
echo 'r:hw_out hello_debug:hello_proc_write ret=$retval:s64' >> kprobe_events

echo 1 > events/kprobes/enable
echo 1 > tracing_on

echo "kprobe test!" > /proc/hello_debug

echo 0 > tracing_on
cat trace
cat kprobe_profile   # Shows hit/miss counters for each probe
```

#### Clean Up Probes (Required Before `rmmod`)
```sh
echo 0 > /sys/kernel/debug/tracing/events/kprobes/enable
echo > /sys/kernel/debug/tracing/kprobe_events
```

---

### Lab D: Magic SysRq — Inspect Live CPU Backtraces & Memory

Enabled via `CONFIG_MAGIC_SYSRQ=y` — useful when a driver, lock, or process hangs:

```sh
# Show backtrace of all active CPUs (prints to dmesg/console)
echo l > /proc/sysrq-trigger
dmesg | tail -n 30

# Show kernel memory summary
echo m > /proc/sysrq-trigger

# Dump state of all tasks
echo t > /proc/sysrq-trigger

# Break into KDB/KGDB (once kgdboc is configured — see Section 5)
echo g > /proc/sysrq-trigger
```

---

### Lab E: Map Any Runtime Kernel Address to Exact C Source Line (`addr2line`)

Because our kernel boots with `nokaslr` (`CONFIG_RANDOMIZE_BASE=n`) and full DWARF debug symbols in `build/kernel/vmlinux`:

1. On BeaglePlay (or QEMU), grab any kernel function or crash address (for example from `/proc/kallsyms` or a panic trace):
   ```sh
   grep ' start_kernel$' /proc/kallsyms
   ```
2. On your Ubuntu host PC, resolve that hex address to the exact C file, function, and line number:
   ```bash
   aarch64-linux-gnu-addr2line -fip -e build/kernel/vmlinux 0x<ADDRESS>
   ```

---

### Lab F: Inspect Active Kernel Config & Device Tree on Target

```sh
# Check active kernel config on the running target (CONFIG_IKCONFIG_PROC=y)
zcat /proc/config.gz | grep K3

# Inspect Device Tree nodes exposed by the kernel
ls /proc/device-tree/
cat /proc/device-tree/model
```

---

## 5. Interactive GDB & KDB on Physical BeaglePlay (KGDB over UART)

With `CONFIG_KGDB=y`, `CONFIG_KGDB_SERIAL_CONSOLE=y`, and `CONFIG_KGDB_KDB=y` enabled, you can attach **`gdb-multiarch`** directly to your live BeaglePlay over your existing 3-pin UART cable (`/dev/ttyUSB0`) — no JTAG hardware required.

### Why We Use a UART Multiplexer (`scripts/kgdb-mux.py`)

BeaglePlay only has **one UART cable** connected (`ttyS2` ↔ `/dev/ttyUSB0`), and two host programs need to share it at the same time:
1. **`picocom`** — for U-Boot, kernel `printk` logs, and your BeaglePlay shell (`~ #`).
2. **`gdb-multiarch`** — for KGDB commands, breakpoints, and stepping.

Linux serial ports cannot be cleanly shared by two processes simultaneously (they steal each other's bytes):
- **Without a multiplexer (`--direct`):** You must close `picocom` before attaching `gdb-multiarch` to `/dev/ttyUSB0`. Once you set a breakpoint (e.g., `b hello_proc_read`) and type `c`, you have no shell open to run `cat /proc/hello_debug` to trigger it, and you cannot see kernel console output while GDB is attached.
- **With `scripts/kgdb-mux.py`:** Works like the Linux kernel project's `kdmx` tool (implemented in zero-dependency Python 3 stdlib so no extra build/package is required):

```text
                                     ┌──► /tmp/beagleplay-console ──► picocom (shell & logs)
BeaglePlay ttyS2 ◄──► /dev/ttyUSB0 ──► kgdb-mux.py
                                     └──► localhost:1235          ──► gdb-multiarch (KGDB)
```

How `kgdb-mux.py` routes traffic on the fly:
- **Normal text** (U-Boot, `printk`, `~ #` shell, `kdb>`) → forwarded to `/tmp/beagleplay-console` (`picocom`).
- **GDB Remote Serial Protocol packets** (`$...#xx` verified by checksum, plus `+`/`-` ACKs) → forwarded to `localhost:1235` (`gdb-multiarch`).
- **GDB `Ctrl-C`** while Linux is running → converted into a serial `BREAK + g` (`SysRq-g`) to pause the kernel from GDB.

*(The multiplexer is optional: if you only want a quick snapshot of a stopped kernel without needing the shell open, close `picocom` after typing `kgdb` and run `./scripts/run-gdb-board.sh --direct`.)*

### Step-by-Step Setup (3 Terminals)

1. **Close any existing `picocom` on `/dev/ttyUSB0`**, then start the UART multiplexer in **Terminal 1**:
   ```bash
   ./scripts/kgdb-mux.py
   ```
2. **Open the BeaglePlay console** in **Terminal 2**:
   ```bash
   picocom -b 115200 /tmp/beagleplay-console
   ```
   Boot your kernel (`reboot` -> `run netboot` in U-Boot), then load `hello_debug.ko` and bind `kgdboc` to `ttyS2`:
   ```sh
   insmod /root/modules/hello_debug.ko
   echo ttyS2,115200 > /sys/module/kgdboc/parameters/kgdboc
   ```
3. **Break into KDB / KGDB** from **Terminal 2** (BeaglePlay shell):
   ```sh
   echo g > /proc/sysrq-trigger
   ```
   You will see the `kdb>` prompt right inside `picocom`:
   - You can run lightweight KDB commands directly inside `picocom` (`bt`, `ps`, `lsmod`, `bp`, `go`) with zero host tools.
   - To switch the UART into GDB Remote Serial Protocol mode, type:
     ```text
     kgdb
     ```
4. **Attach `gdb-multiarch`** in **Terminal 3**:
   ```bash
   ./scripts/run-gdb-board.sh
   ```
   Once attached, debug real hardware just like QEMU:
   ```gdb
   (gdb) bt
   (gdb) lx-ps
   (gdb) lx-symbols /path/to/linux-kernel-deep-dive/modules/hello_debug
   (gdb) b hello_proc_read
   (gdb) c
   ```
5. **Trigger the breakpoint** in **Terminal 2** (`picocom`):
   ```sh
   cat /proc/hello_debug
   ```
   **Terminal 3** (GDB) stops right inside `hello_proc_read()` on your real BeaglePlay! Inspect `p g_state`, step with `n`, then resume with `c` (or `detach` to release GDB cleanly).

> **Tips & Limitations:**
> - **NFS root & pauses:** While paused at a breakpoint, KGDB freezes all 4 Cortex-A53 cores, so keep pauses reasonably short to avoid NFS timeout messages. Once you `c` (continue), NFS resumes automatically.
> - **Early boot:** KGDB cannot debug code before `ttyS2` initializes — use QEMU (`./scripts/run-qemu.sh --debug`) or hardware JTAG for early boot and U-Boot debugging.

---

## 6. Hardware JTAG Debugging on BeaglePlay (SEGGER J-Link + OpenOCD)

If you later want hardware-level debugging of BeaglePlay — including **U-Boot**, **early kernel boot before `ttyS2` initializes**, or hard lockups where KGDB cannot respond — you can use a **SEGGER J-Link** with **OpenOCD + `gdb-multiarch`** against `build/kernel/vmlinux`.

Before connecting any JTAG probe, verify these two critical hardware requirements:

### 1. Voltage Level: 1.8V Required (Safety Warning!)

BeaglePlay's AM6254 JTAG pins (`VDDSHV_MCU` domain) operate at **1.8V**, **not 3.3V**:

- **J-Link BASE / PLUS / PRO / ULTRA+ / full-size EDU:** Support **1.2V–5.0V** automatically via Pin 1 (`VTref`) → **safe to use**.
- **J-Link EDU Mini:**
  - Older Micro-USB **V1** is **3.3V-only** — **do not connect it to BeaglePlay's 1.8V JTAG** (risk of permanent damage to the AM6254 SoC).
  - Even **V2** is primarily oriented toward Cortex-M/SWD, whereas the TI AM6254 requires full 4-wire JTAG (`TCK`, `TMS`, `TDI`, `TDO`).

### 2. Physical Connector (Tag-Connect `TC2050`)

BeaglePlay does not have a standard 20-pin shrouded JTAG header. Instead, the PCB has two 10-pin **Tag-Connect (`TC2050`)** spring-pin footprints:

- **AM625 JTAG** (located near the main AM6254 SoC) — **use this one** for Linux / Cortex-A53 / U-Boot debugging.
- **CC1352 JTAG** (for the onboard wireless MCU) — **do not confuse the two**.

To connect a 20-pin J-Link probe, you need:
- A **Tag-Connect `TC2050-IDC`** cable (or `TC2050-IDC-NL` with retaining clip), plus
- A **10-pin-to-20-pin ARM JTAG adapter** with `VTref` wired to the target's 1.8V reference pin.

### 3. Software Setup (Once Wired)

TI's AM6254 uses the K3 CoreSight debug architecture:
- Run **OpenOCD** with `interface/jlink.cfg` and `target/ti_k3.cfg` (setting `set SOC am625`).
- Connect **`gdb-multiarch`** to OpenOCD's GDB server port using your existing `build/kernel/vmlinux` and `lx-*` Linux helper scripts.
