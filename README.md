# Linux Kernel Deep Dive (Mainline 6.12 LTS — QEMU & BeaglePlay)

A complete workspace for building **mainline Linux 6.12 LTS** for the **BeaglePlay (TI AM6254 ARM64)** board, learning kernel internals interactively with **QEMU + GDB**, deploying fast over **TFTP + NFS** to real hardware, and debugging live on-board with **`dynamic_debug`**, **`ftrace`**, **`kprobe_events`**, and **KGDB/KDB over UART**.

---

## Directory Layout

```text
linux-kernel-deep-dive/
├── kernel/
│   ├── linux/                    # Mainline Linux 6.12 LTS git repo (fetched via fetch-sources.sh, gitignored)
│   └── beagleplay-debug.config   # Debug, GDB scripts, ftrace, kprobes, KGDB/KDB, and NFS root config fragment
├── build/                        # Out-of-tree build outputs for kernel & BusyBox (gitignored)
├── modules/
│   └── hello_debug/              # Sample out-of-tree kernel module (/proc/hello_debug)
├── rootfs/                       # BusyBox source & staging tree (gitignored)
├── initramfs/                    # Packed initramfs.cpio.gz for QEMU (gitignored)
├── tftpboot/                     # TFTP server folder: Image, Image.gz, k3-am625-beagleplay.dtb (gitignored)
├── nfsroot/                      # NFS root filesystem for BeaglePlay network boot (gitignored)
├── scripts/
│   ├── install-deps.sh           # Install Ubuntu host build, QEMU, GDB, and TFTP/NFS packages
│   ├── fetch-sources.sh          # Clone mainline Linux 6.12 LTS & download BusyBox 1.36.1
│   ├── build-kernel.sh           # Configure & build ARM64 kernel, DTB, modules, GDB scripts (--fast supported)
│   ├── build-rootfs.sh           # Cross-compile static ARM64 BusyBox & pack QEMU initramfs + NFS rootfs
│   ├── run-qemu.sh               # Boot ARM64 kernel in QEMU (--debug to pause for GDB)
│   ├── run-gdb.sh                # Attach gdb-multiarch to QEMU with vmlinux & lx-* helper scripts
│   ├── kgdb-mux.py               # Multiplex /dev/ttyUSB0 into console PTY (picocom) + TCP port (KGDB)
│   ├── run-gdb-board.sh          # Attach gdb-multiarch to physical BeaglePlay running KGDB
│   ├── setup-tftp-nfs.sh         # Configure host tftpd-hpa and nfs-kernel-server (run with sudo)
│   └── deploy-netboot.sh         # Copy Image, DTB, and modules into tftpboot/ and nfsroot/
└── docs/
    ├── architecture-and-tools.md # Detailed guide to every technology, kernel config, and KGDB architecture
    ├── debugging-guide.md        # Hands-on QEMU+GDB, ftrace, kprobes, SysRq, KGDB/KDB, and JTAG guide
    └── beagleplay-netboot.md     # Physical BeaglePlay UART, U-Boot TFTP/NFS, bootargs, and DDR memory map
```

---

## One-Time Setup (New Users)

Run these steps once on a fresh Ubuntu/Debian host (`x86_64`) after cloning this repository:

### 1. Clone this repository
```bash
git clone https://github.com/hilmicanguven/linux-kernel-deep-dive.git
cd linux-kernel-deep-dive
```

### 2. Install host dependencies
Installs the `aarch64-linux-gnu` cross-compiler, kernel build tools, `qemu-system-aarch64`, `gdb-multiarch`, `tftpd-hpa`, `nfs-kernel-server`, and `picocom`:
```bash
./scripts/install-deps.sh
```

### 3. Download Linux 6.12 LTS & BusyBox 1.36.1 sources
```bash
./scripts/fetch-sources.sh
```

### 4. Perform the initial full ARM64 kernel build
Configures `defconfig` + `kernel/beagleplay-debug.config` and builds `Image`, `Image.gz`, `vmlinux`, all in-tree modules, `ti/k3-am625-beagleplay.dtb`, and `scripts_gdb`:
```bash
./scripts/build-kernel.sh
```
*(The first full build takes several minutes; subsequent rebuilds are incremental.)*

### 5. Build the sample module & ARM64 BusyBox rootfs/initramfs
```bash
make -C modules/hello_debug
./scripts/build-rootfs.sh
```
This cross-compiles static BusyBox for `arm64`, copies `hello_debug.ko` into `/root/modules/`, packs `initramfs/initramfs.cpio.gz` for QEMU, and populates `nfsroot/` for BeaglePlay.

### 6. *(Optional — for physical BeaglePlay)* Configure TFTP & NFS servers
Pass your direct-Ethernet subnet (e.g. `192.168.10.0/24`), LAN router subnet (e.g. `192.168.1.0/24`), or `*` for any local client:
```bash
sudo ./scripts/setup-tftp-nfs.sh 192.168.10.0/24
./scripts/deploy-netboot.sh
```

---

## Usage

### 1. Rebuild Kernel & Start QEMU Again

Follow these steps whenever you modify kernel source code, kernel configuration, or a kernel module and want to test it in QEMU:

1. **Enter the project folder:**
   ```bash
   cd /path/to/linux-kernel-deep-dive
   ```

2. **(Optional) Change kernel configuration:**
   - Interactive `menuconfig`:
     ```bash
     make -C kernel/linux O="$(pwd)/build/kernel" \
          ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- menuconfig
     ```
   - Or regenerate `.config` from `defconfig` + `kernel/beagleplay-debug.config`:
     ```bash
     RECONFIG=1 ./scripts/build-kernel.sh
     ```

3. **Rebuild the ARM64 kernel:**
   - **Fast rebuild (recommended when editing core kernel `.c` files):**
     ```bash
     ./scripts/build-kernel.sh --fast
     ```
     Rebuilds only `Image` / `vmlinux` (skips `modules`, `Image.gz`, DTB, and `scripts_gdb`) and updates `tftpboot/Image`.
   - **Full rebuild (needed if you changed in-tree modules, Device Tree `.dts`, or `.config`):**
     ```bash
     ./scripts/build-kernel.sh
     ```

4. **(Optional) Rebuild custom modules & update QEMU initramfs:**
   If you edited `modules/hello_debug/hello_debug.c` (or changed module-related kernel headers/config):
   ```bash
   make -C modules/hello_debug
   ./scripts/build-rootfs.sh
   ```

5. **Start QEMU:**
   - **Option A — Boot normally into the BusyBox shell:**
     ```bash
     ./scripts/run-qemu.sh
     ```
   - **Option B — Boot paused for GDB debugging:**
     - **Terminal 1** (QEMU paused on TCP port `1234`):
       ```bash
       ./scripts/run-qemu.sh --debug
       ```
     - **Terminal 2** (attach `gdb-multiarch` with `vmlinux` and `lx-*` Linux scripts):
       ```bash
       ./scripts/run-gdb.sh
       ```
     - Inside GDB:
       ```gdb
       hbreak start_kernel
       c
       ```
   - **Option C — Boot QEMU with GDB enabled but not paused:**
     ```bash
     ./scripts/run-qemu.sh --gdb-nowait
     ```

> **Exiting QEMU:** Press `Ctrl-A`, release both keys, then press `X` (or run `poweroff -f` inside the guest shell).

---

### 2. Run & Debug the Sample Module (`hello_debug.ko`)

`make -C modules/hello_debug` compiles [`modules/hello_debug/hello_debug.c`](modules/hello_debug/hello_debug.c) into `hello_debug.ko`, and `./scripts/build-rootfs.sh` (or `./scripts/deploy-netboot.sh`) copies it to `/root/modules/hello_debug.ko`.

1. **Load, interact with, and unload the module inside QEMU (or BeaglePlay):**
   ```sh
   # Load the module (or pass a custom parameter: greeting="Hi from BeaglePlay")
   insmod /root/modules/hello_debug.ko

   # Confirm it is loaded
   lsmod

   # Read from /proc/hello_debug (calls hello_proc_read)
   cat /proc/hello_debug

   # Write to /proc/hello_debug (calls hello_proc_write)
   echo "testing kernel module" > /proc/hello_debug

   # Read again to see read_count, write_count, and last_msg update
   cat /proc/hello_debug

   # View kernel logs printed by the module
   dmesg | grep hello_debug

   # Unload the module (calls hello_debug_exit)
   rmmod hello_debug
   ```

2. **Enable `pr_debug()` logs at runtime (`dynamic_debug`):**
   ```sh
   echo 'module hello_debug +pfl' > /sys/kernel/debug/dynamic_debug/control
   cat /proc/hello_debug
   dmesg | tail -n 5
   echo 'module hello_debug -pfl' > /sys/kernel/debug/dynamic_debug/control
   ```

3. **Step through `hello_debug.ko` live in GDB:**
   - Start QEMU with `./scripts/run-qemu.sh --debug` and attach `./scripts/run-gdb.sh` (`c` to boot).
   - In the QEMU shell, load the module: `insmod /root/modules/hello_debug.ko`.
   - In GDB, press `Ctrl-C` and load module symbols + breakpoints:
     ```gdb
     lx-symbols /path/to/linux-kernel-deep-dive/modules/hello_debug
     b hello_proc_read
     b hello_proc_write
     c
     ```
   - Trigger from QEMU (`echo "hi" > /proc/hello_debug` or `cat /proc/hello_debug`) — GDB stops inside `hello_debug.c`, where you can step (`n`) and inspect state (`p g_state`).

---

### 3. Deploy & Boot on Physical BeaglePlay (TFTP + NFS)

1. **Stage updated kernel, DTB, in-tree modules, and custom `.ko` modules:**
   ```bash
   ./scripts/deploy-netboot.sh
   ```
2. **Open the BeaglePlay UART console:**
   ```bash
   picocom -b 115200 /dev/ttyUSB0
   ```
3. **Define the saved U-Boot helper command (`run netboot`) once** at the U-Boot `=>` prompt (direct static Ethernet `192.168.10.2` ↔ `192.168.10.1`; replace `/path/to/linux-kernel-deep-dive/nfsroot` with your absolute `nfsroot` path):
   ```text
   setenv ipaddr 192.168.10.2
   setenv serverip 192.168.10.1
   setenv netmask 255.255.255.0
   setenv nfsdir /path/to/linux-kernel-deep-dive/nfsroot

   setenv conarg 'console=ttyS2,115200n8 earlycon=ns16550a,mmio32,0x02800000'
   setenv set_nfsarg 'setenv nfsarg root=/dev/nfs nfsroot=${serverip}:${nfsdir},v3,tcp'
   setenv set_iparg 'setenv iparg ip=${ipaddr}:${serverip}::${netmask}:beagleplay:eth0:off'
   setenv set_bootargs 'setenv bootargs ${conarg} ${nfsarg} ${iparg} rw nokaslr'
   setenv netload 'tftp 0x82000000 Image && tftp 0x88000000 k3-am625-beagleplay.dtb'
   setenv netboot 'run set_nfsarg set_iparg set_bootargs && run netload && booti 0x82000000 - 0x88000000'
   saveenv
   ```
   After saving, boot Linux anytime from U-Boot with:
   ```text
   run netboot
   ```

See [docs/beagleplay-netboot.md](docs/beagleplay-netboot.md) for DHCP setup, a full parameter-by-parameter explanation of `bootargs`, BeaglePlay's DDR memory map, how `booti` hands control to Linux, and troubleshooting.

---

### 4. Debug Live on Physical BeaglePlay (Tracing & KGDB/KDB over UART)

All on-board debugging features are enabled out of the box in [`kernel/beagleplay-debug.config`](kernel/beagleplay-debug.config):

- **Non-intrusive runtime tracing (zero CPU pauses):** `dynamic_debug`, `ftrace` (`function_graph`), `kprobe_events` (capture live arguments & return values), Magic SysRq (`echo l > /proc/sysrq-trigger`), and `aarch64-linux-gnu-addr2line` against `build/kernel/vmlinux`.
- **Interactive GDB + KDB over your existing UART cable (no JTAG required):**
  1. **Terminal 1** (start UART multiplexer; close any existing `picocom` on `/dev/ttyUSB0` first):
     ```bash
     ./scripts/kgdb-mux.py
     ```
  2. **Terminal 2** (open console, bind `kgdboc`, break into `kdb>`, switch to `kgdb`):
     ```bash
     picocom -b 115200 /tmp/beagleplay-console
     ```
     On BeaglePlay:
     ```sh
     echo ttyS2,115200 > /sys/module/kgdboc/parameters/kgdboc
     echo g > /proc/sysrq-trigger
     # At kdb>, type: kgdb
     ```
  3. **Terminal 3** (attach `gdb-multiarch` with `vmlinux` + `lx-*` scripts):
     ```bash
     ./scripts/run-gdb-board.sh
     ```

See [docs/debugging-guide.md](docs/debugging-guide.md) for full hands-on labs, a side-by-side comparison of debugging methods, and 1.8V hardware JTAG (SEGGER J-Link + OpenOCD) requirements.

---

### 5. Scripts Reference

| Script | Description | Options / Environment Variables |
|---|---|---|
| [`scripts/install-deps.sh`](scripts/install-deps.sh) | Installs Ubuntu cross-compiler, kernel build tools, QEMU, `gdb-multiarch`, TFTP, NFS, and `picocom` (`sudo apt`). | None |
| [`scripts/fetch-sources.sh`](scripts/fetch-sources.sh) | Clones mainline Linux `6.12.y` LTS into `kernel/linux/` and downloads BusyBox `1.36.1` into `rootfs/`. | None (safe to re-run; skips existing sources) |
| [`scripts/build-kernel.sh`](scripts/build-kernel.sh) | Configures and cross-compiles the ARM64 kernel, BeaglePlay DTB, modules, and GDB Python scripts. | `--fast` / `-f` (or `FAST=1`): rebuild `Image` only<br>`RECONFIG=1`: regenerate `.config`<br>`JOBS=N`: parallel make jobs |
| [`scripts/build-rootfs.sh`](scripts/build-rootfs.sh) | Cross-compiles static ARM64 BusyBox, copies custom `.ko` modules into `/root/modules/`, packs `initramfs/initramfs.cpio.gz`, and syncs `nfsroot/`. | `REBUILD_BB=1`: force BusyBox recompile<br>`JOBS=N`: parallel make jobs |
| [`scripts/run-qemu.sh`](scripts/run-qemu.sh) | Launches `qemu-system-aarch64` (`-machine virt -cpu cortex-a53`) with the built kernel and initramfs. | `--debug` / `-d`: pause at reset for GDB<br>`--gdb-nowait`: enable GDB without pausing<br>`GDB_PORT=1234`: override GDB port |
| [`scripts/run-gdb.sh`](scripts/run-gdb.sh) | Starts `gdb-multiarch` against `build/kernel/vmlinux`, auto-loads `vmlinux-gdb.py`, and connects to QEMU. | `GDB_PORT=1234`: override GDB port |
| [`scripts/kgdb-mux.py`](scripts/kgdb-mux.py) | Splits `/dev/ttyUSB0` into `/tmp/beagleplay-console` (`picocom`) and TCP `localhost:1235` (`gdb-multiarch`) for KGDB over a single UART. | `-d /dev/ttyUSB0`, `-b 115200`, `-p 1235`, `--host 127.0.0.1`, `--link /tmp/beagleplay-console`, `-v` |
| [`scripts/run-gdb-board.sh`](scripts/run-gdb-board.sh) | Attaches `gdb-multiarch` (`vmlinux` + `lx-*` scripts) to a live BeaglePlay running KGDB. | `--direct`: connect directly to `/dev/ttyUSB0`<br>`GDB_PORT=1235`, `SERIAL_DEV=/dev/ttyUSB0`, `BAUD=115200` |
| [`scripts/setup-tftp-nfs.sh`](scripts/setup-tftp-nfs.sh) | One-time `sudo` setup configuring `/etc/default/tftpd-hpa` and `/etc/exports` for `tftpboot/` and `nfsroot/`. | `sudo ./scripts/setup-tftp-nfs.sh [SUBNET]` (default `192.168.1.0/24`) |
| [`scripts/deploy-netboot.sh`](scripts/deploy-netboot.sh) | Copies `Image`, `Image.gz`, `k3-am625-beagleplay.dtb` to `tftpboot/` and installs in-tree + custom modules into `nfsroot/`. | None |

---

## Documentation
- [Technologies, Kernel Config & KGDB Architecture Guide](docs/architecture-and-tools.md)
- [Hands-On Kernel Debugging Guide (QEMU + GDB, ftrace, kprobes, KGDB/KDB, JTAG)](docs/debugging-guide.md)
- [BeaglePlay TFTP + NFS Network Boot & U-Boot Guide](docs/beagleplay-netboot.md)
