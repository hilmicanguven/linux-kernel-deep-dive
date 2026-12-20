# BeaglePlay Linux Kernel Development: Technologies & Tools Guide

This document explains every technology and tool used in this project, **what it is**, **why we use it**, and **how all the pieces fit together** for both local **QEMU + GDB** kernel debugging and real **BeaglePlay (TI AM625)** hardware development.

---

## 1. High-Level Architecture

You develop and compile on your **x86_64 Ubuntu PC (Host)**, and run the **ARM64 (AArch64)** Linux kernel on two targets using the exact same `Image` binary:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    Ubuntu x86_64 Host PC                                │
│                                                                         │
│  [Mainline Linux 6.12 LTS Source] ──(aarch64-linux-gnu-gcc)──┐          │
│                                                              ▼          │
│                                     ┌─────────────────────────────────┐ │
│                                     │ Build Outputs (build/kernel)    │ │
│                                     │  • Image / Image.gz (kernel)    │ │
│                                     │  • vmlinux (ELF + DWARF debug)  │ │
│                                     │  • k3-am625-beagleplay.dtb      │ │
│                                     │  • *.ko (kernel modules)        │ │
│                                     └───────────┬─────────────┬───────┘ │
│                                                 │             │         │
│       ┌─────────────────────────────────────────┘             │         │
│       ▼ (Local software debugging)                            ▼         │
│  ┌──────────────────────────┐                   ┌─────────────────────┐ │
│  │ QEMU (qemu-system-aarch64)│                  │ TFTP + NFS Servers  │ │
│  │  • Boots Image + BusyBox │                   │  • TFTP: Image, DTB │ │
│  │    initramfs in ~1s      │                   │  • NFS: rootfs      │ │
│  │  • Exposes GDB stub :1234│                   └──────────┬──────────┘ │
│  └────────────▲─────────────┘                              │            │
│               │ TCP :1234                                  │ Ethernet   │
│  ┌────────────┴─────────────┐                              │            │
│  │ gdb-multiarch + vmlinux  │                              ▼            │
│  │  • Breakpoints, stepping │                   ┌─────────────────────┐ │
│  │  • Inspect structs/regs  │                   │ Physical BeaglePlay │ │
│  │  • lx-dmesg, lx-lsmod    │                   │ (TI AM6254 ARM64)   │ │
│  └────────────┬─────────────┘                   │  • U-Boot fetches   │ │
│               │ (optional KGDB via kgdb-mux.py) │    kernel over TFTP │ │
│               └─────────────────── UART ───────►│  • Mounts rootfs    │ │
│                                   /dev/ttyUSB0  │    over NFS         │ │
│                                                 │  • UART console via │ │
│                                                 │    picocom + KGDB   │ │
│                                                 └─────────────────────┘ │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Core Questions Answered

### Why Mainline Linux 6.12 LTS?
- **Long-Term Support (LTS):** Supported by upstream maintainers until **December 2028**, receiving security and stability fixes without breaking internal kernel APIs while you learn.
- **Full Upstream BeaglePlay Support:** The Texas Instruments AM625 SoC (`CONFIG_ARCH_K3`) and BeaglePlay Device Tree (`arch/arm64/boot/dts/ti/k3-am625-beagleplay.dtb`) are fully supported in mainline 6.12 (older LTS kernels like 6.1 had incomplete upstream support).
- **Clean Upstream Codebase:** Unlike vendor-forked kernels, mainline Linux is the cleanest place to read kernel subsystems, follow upstream documentation, and learn standard driver patterns.
- **Ubuntu 22.04 Toolchain Compatibility:** Compiles cleanly with Ubuntu 22.04's `gcc-aarch64-linux-gnu` (GCC 11.4) with no manual toolchain upgrades required.
- **Modern Kernel Internals:** Includes modern subsystems (such as mainline `PREEMPT_RT`, folios, maple tree, modern `ftrace` and GDB helper scripts).

### What is BusyBox and Why Do We Use It?
- **What it is:** A single small executable (~1–2 MB when statically linked) that implements dozens of essential Linux user-space utilities (`sh`, `ls`, `cat`, `mount`, `insmod`, `rmmod`, `dmesg`, `ps`, `ip`, `vi`, etc.) inside one binary. Individual commands are just symbolic links pointing to `/bin/busybox`.
- **Why we need it:** The Linux kernel alone does not include a shell or user-space programs. At the very end of kernel boot, the kernel launches `/init` (PID 1). Without a root filesystem containing an `/init` program and a shell, the kernel panics (`Unable to mount root fs`).
- **Why BusyBox instead of full Debian at first:**
  - Builds in ~15 seconds for `arm64`.
  - Packs into a tiny `initramfs.cpio.gz` (~2 MB) that boots in QEMU in ~1 second.
  - Zero background services or systemd noise—`dmesg` and process lists (`ps`) stay clean so you can clearly see what the kernel is doing.
  - Our `/init` (and `/sbin/init`) script mounts `/proc`, `/sys`, `/dev`, `/dev/pts`, and `/sys/kernel/debug` (`debugfs`), then launches the shell via `setsid cttyhack /bin/sh` so job control and `Ctrl-C` work properly over both QEMU and BeaglePlay UART consoles.
  - Works as a starter **NFS rootfs** for BeaglePlay too (and you can later switch your NFS export to a full Debian ARM64 rootfs whenever you want `apt`, Python, etc.).

### How Does QEMU Fit In? Will I Still Use My BeaglePlay Board?
**Yes — you will use both!** They solve different parts of kernel learning:

| Aspect | QEMU (`qemu-system-aarch64`) | Real BeaglePlay Board (TFTP + NFS) |
|---|---|---|
| **Kernel binary** | Same ARM64 `Image` | Same ARM64 `Image` |
| **Source-level GDB stepping** | Built-in (`-s -S`) — pause CPU at `start_kernel()`, single-step C/ASM, inspect memory & registers with zero extra hardware | Built-in **KGDB + KDB over UART** (`scripts/kgdb-mux.py` + `scripts/run-gdb-board.sh`) once UART initializes, or optional 1.8V hardware **JTAG** (e.g., SEGGER J-Link / XDS110 + OpenOCD) for early boot |
| **Crash recovery** | Instant (`Ctrl-A X` and restart in 1s) | Reboot board (a few seconds via U-Boot `run netboot`) |
| **Best for learning** | Core kernel internals: boot sequence, memory management, scheduler, syscalls, locking, VFS, basic char/misc modules | Real hardware & drivers: Device Tree (`k3-am625-beagleplay.dtb`), GPIO, I2C, SPI, Ethernet, USB, real interrupts & DMA |
| **Runtime debugging** | GDB + `printk` + `dynamic_debug` + `ftrace` + `kprobes` | UART serial console (`dmesg`/`printk`), `dynamic_debug`, `ftrace`, `kprobes`, Magic SysRq, `addr2line`, `/sys`, `/proc`, and live `KGDB`/`KDB` |

Using **QEMU + GDB** first lets you *see inside the running kernel line by line* without risking bricking anything or buying JTAG hardware, and then **TFTP + NFS** lets you run your changes on the **real BeaglePlay** in seconds without constantly pulling out and flashing an SD card.

---

## 3. Complete Reference of Tools & Technologies

### Cross-Compilation & Kernel Build Tools

| Tool / Package | What It Is | Why We Use It |
|---|---|---|
| **`gcc-aarch64-linux-gnu`** & **`binutils-aarch64-linux-gnu`** | ARM64 (64-bit) cross-compiler, assembler, and linker running on x86_64 | Your PC is `x86_64`, while BeaglePlay's TI AM6254 has quad-core ARM Cortex-A53 (`arm64`) CPUs. Setting `ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-` compiles ARM64 machine code on your faster PC. |
| **`build-essential`** (`make`, host `gcc`) | Standard host C compiler and GNU Make | The kernel build system (`kbuild`) compiles host helper tools (`fixdep`, `conf`, `mconf`, `objtool`) that run on your PC during the kernel build. |
| **`bison`** & **`flex`** | Parser and lexer generators | Required by `kbuild` to compile Kconfig parsers and the Device Tree compiler (`dtc`). |
| **`bc`** | Arbitrary-precision calculator | Used by kernel build scripts to compute time/constant headers (`include/generated/timeconst.h`). |
| **`libssl-dev`**, **`libelf-dev`**, **`libncurses-dev`** | Development libraries (OpenSSL, ELF, ncurses) | Needed for module signing/certs (`libssl`), ELF processing (`libelf`), and interactive `make menuconfig` terminal UI (`libncurses`). |
| **`device-tree-compiler`** (`dtc`) | Compiler/decompiler for Device Tree files (`.dts` ↔ `.dtb`) | Lets you inspect, compile, or decompile `k3-am625-beagleplay.dtb` to understand how hardware peripherals are described to the kernel. |
| **`u-boot-tools`** (`mkimage`) | U-Boot image utilities | Useful for working with U-Boot boot scripts (`boot.scr`) or legacy/FIT images on BeaglePlay. |
| **`git`** | Distributed version control | Clones Linux 6.12 LTS, tracks your kernel experiments/patches, and lets you explore kernel history (`git log`, `git grep`, `git diff`). |

### Key Kernel Build Artifacts

| File | Description |
|---|---|
| **`arch/arm64/boot/Image`** (and `Image.gz`) | The raw (or gzip-compressed) bootable ARM64 kernel binary loaded into RAM by QEMU or BeaglePlay's U-Boot. Stripped of debug symbols so it stays small and fast to load. |
| **`vmlinux`** | The uncompressed ELF executable of the kernel **with full DWARF debug symbols** (hundreds of MB). Not booted directly; loaded into `gdb-multiarch` on your host so GDB knows function names, C source lines, and struct layouts. |
| **`arch/arm64/boot/dts/ti/k3-am625-beagleplay.dtb`** | Compiled **Device Tree Blob** describing the BeaglePlay board's hardware (CPU cores, RAM, UARTs, Ethernet PHY, I2C/SPI buses, GPIO pins, Wi-Fi, mikroBUS/Grove/Qwiic headers). ARM64 systems do not auto-discover most SoC peripherals like x86 PCI/ACPI does—the bootloader passes this `.dtb` to the kernel at boot. |
| **`*.ko` (Kernel Modules)** | Dynamically loadable drivers/code loaded at runtime with `insmod` / `modprobe` and unloaded with `rmmod`. |
| **`scripts/gdb/vmlinux-gdb.py`** | Official Linux kernel Python extensions for GDB (`CONFIG_GDB_SCRIPTS=y`), adding commands like `lx-dmesg`, `lx-ps`, `lx-lsmod`, `lx-symbols`, and `lx-cmdline`. |

### Emulation & Debugging Tools

| Tool / Package | What It Is | Why We Use It |
|---|---|---|
| **`qemu-system-arm`** (provides `qemu-system-aarch64`) | Full-system ARM64 hardware emulator | Boots our ARM64 kernel with `-M virt -cpu cortex-a53` (matching BeaglePlay's Cortex-A53 CPU core!) and opens a GDB server on TCP port `1234` (`-s -S`). |
| **`gdb-multiarch`** | GNU Debugger compiled with support for non-host architectures (`aarch64`) | Standard Ubuntu `gdb` only debugs `x86_64`. `gdb-multiarch` connects to QEMU's ARM64 stub (`target remote :1234`) or BeaglePlay's KGDB stub (`target remote :1235` via `kgdb-mux.py`), reads ARM64 registers, and maps addresses back to Linux C source files via `vmlinux`. |
| **`aarch64-linux-gnu-addr2line`** (from `binutils-aarch64-linux-gnu`) | Address-to-source-line resolver for ELF binaries | Resolves any runtime kernel hex address from `/proc/kallsyms`, `dmesg`, or panic traces back to the exact C filename, function, and line number in `build/kernel/vmlinux`. |
| **`cpio`** | Archive utility | Packages our BusyBox directory tree into an `initramfs.cpio.gz` archive that the kernel unpacks directly into RAM at boot. |

### BeaglePlay Network Boot & Hardware Console Tools

| Tool / Package | What It Is | Why We Use It |
|---|---|---|
| **`tftpd-hpa`** (TFTP Server) | Trivial File Transfer Protocol server (UDP port 69) | BeaglePlay's **U-Boot** bootloader downloads `Image` and `k3-am625-beagleplay.dtb` over Ethernet from your PC's TFTP directory (`tftpboot/`) directly into RAM on every boot—no SD card swapping. |
| **`nfs-kernel-server`** (NFS Server) | Network File System server | After booting the kernel, BeaglePlay mounts your PC's `nfsroot/` folder over Ethernet as its `/` root filesystem (`root=/dev/nfs`). When you compile a new `.ko` module on your PC and copy it into `nfsroot/`, it appears *immediately* on the BeaglePlay! |
| **`picocom`** | Lightweight serial terminal emulator | Connects to BeaglePlay's **3-pin UART debug header** (via a USB-to-TTL 3.3V adapter) so you can interact with U-Boot, watch early kernel boot logs, and get a Linux console even if networking isn't up yet. |

---

## 4. Important Kernel Debug Config Options We Enable

To make debugging smooth and informative, we apply the configuration fragment [`kernel/beagleplay-debug.config`](../kernel/beagleplay-debug.config) on top of ARM64 `defconfig`:

- **`CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT=y`**: Embeds C source filenames, line numbers, variable names, and struct definitions into `vmlinux` for GDB and `addr2line`.
- **`CONFIG_DEBUG_INFO_REDUCED=n`**: Keeps complete type/struct definitions so GDB can print full kernel structs (like `struct task_struct` or `struct net_device`).
- **`CONFIG_GDB_SCRIPTS=y`**, **`CONFIG_FRAME_POINTER=y`**, **`CONFIG_KALLSYMS_ALL=y`**: Builds `vmlinux-gdb.py` helper commands (`lx-dmesg`, `lx-ps`, `lx-lsmod`, `lx-symbols`), improves stack backtraces, and exposes all kernel symbols in `/proc/kallsyms`.
- **`CONFIG_RANDOMIZE_BASE=n`** (paired with `nokaslr` on the kernel command line): Disables Kernel Address Space Layout Randomization so symbol addresses in `vmlinux` match runtime addresses in GDB, `ftrace`, `/proc/kallsyms`, and `addr2line`.
- **`CONFIG_DEBUG_KERNEL=y`**, **`CONFIG_DYNAMIC_DEBUG=y`**, **`CONFIG_FTRACE=y`**, **`CONFIG_FUNCTION_TRACER=y`**, **`CONFIG_FUNCTION_GRAPH_TRACER=y`**, **`CONFIG_DEBUG_FS=y`**: Enables runtime call-tree tracing (`ftrace`) and per-file/per-function `pr_debug()` toggling via `/sys/kernel/debug` on both QEMU and BeaglePlay.
- **`CONFIG_KPROBES=y`**, **`CONFIG_KRETPROBES=y`**, **`CONFIG_KPROBE_EVENTS=y`**: Enables dynamic probes on kernel/module functions via `/sys/kernel/debug/tracing/kprobe_events` to capture live arguments and return values without halting the CPUs.
- **`CONFIG_MAGIC_SYSRQ=y`**, **`CONFIG_IKCONFIG_PROC=y`**, **`CONFIG_DETECT_HUNG_TASK=y`**: Enables `/proc/sysrq-trigger` (CPU backtraces, memory dumps, KDB/KGDB entry), `/proc/config.gz` runtime config inspection, and hung-task warnings.
- **`CONFIG_KGDB=y`**, **`CONFIG_KGDB_SERIAL_CONSOLE=y`**, **`CONFIG_KGDB_KDB=y`**, **`CONFIG_KDB_DEFAULT_ENABLE=0x1`**: Builds the in-kernel GDB stub (`KGDB`), UART console transport (`kgdboc` + `CONFIG_CONSOLE_POLL=y`), and interactive on-console `kdb>` debugger so `gdb-multiarch` can debug the live BeaglePlay over UART without JTAG hardware.
- **`CONFIG_ARCH_K3=y`**, **`CONFIG_IP_PNP=y`**, **`CONFIG_ROOT_NFS=y`**, **`CONFIG_NFS_FS=y`** (`V3`/`V4`): Enables TI AM6254 SoC support and lets the BeaglePlay kernel configure Ethernet at boot and mount its `/` root filesystem over NFS.

---

## 5. How GDB, KGDB, KDB, and `kgdboc` Work on Real Hardware

### What is GDB (`gdb-multiarch`)?
**GDB (GNU Debugger)** runs on your **x86_64 Ubuntu PC** and loads `build/kernel/vmlinux` (which contains all DWARF C source lines, function addresses, and struct definitions). Because BeaglePlay is ARM64 (`aarch64`), we use `gdb-multiarch`.

GDB controls a remote target by speaking the **GDB Remote Serial Protocol (RSP)** — short text packets such as:
- `$g#67` — *"send me all CPU registers"*
- `$Z0,<addr>,4#xx` — *"insert a breakpoint at `<addr>`"*
- `$c#63` — *"continue execution"*

The program on the target side that answers these packets is called a **GDB stub**:
- In **QEMU**, QEMU itself provides the GDB stub on TCP `:1234`.
- With **JTAG**, OpenOCD + a hardware probe (e.g. SEGGER J-Link) provide the stub.
- On **BeaglePlay over UART**, **KGDB** is that stub.

### What are KGDB, KDB, and `kgdboc`?
- **KGDB (Kernel GDB):** A GDB stub compiled directly into the Linux kernel (`CONFIG_KGDB=y`). When a breakpoint hits (or you trigger `echo g > /proc/sysrq-trigger`):
  1. The ARM64 CPU hits a `brk` instruction and enters the kernel debug trap handler (`arch/arm64/kernel/kgdb.c`).
  2. KGDB freezes **all 4 Cortex-A53 cores** so kernel memory cannot change while you inspect it.
  3. Because interrupts are disabled while frozen, KGDB switches the UART driver (`8250_omap`) into **polling mode** (`CONFIG_CONSOLE_POLL=y`) so it can still send/receive bytes over `ttyS2`.
  4. KGDB exchanges RSP packets with `gdb-multiarch` on your PC until you send `c` (`continue`), then resumes all cores.
- **KDB (`CONFIG_KGDB_KDB=y`):** A lightweight built-in text debugger (`kdb>`) sharing the same kernel debug core. It runs directly inside `picocom` (`bt`, `ps`, `lsmod`, `go`), and typing `kgdb` at `kdb>` switches the UART into GDB RSP mode.
- **`kgdboc` (KGDB Over Console, `CONFIG_KGDB_SERIAL_CONSOLE=y`):** The kernel glue driver that binds KGDB to a serial port. Writing `echo ttyS2,115200 > /sys/module/kgdboc/parameters/kgdboc` attaches KGDB to BeaglePlay's debug UART at runtime without needing U-Boot changes.

### End-to-End Architecture in This Project

```text
Ubuntu PC                                                 BeaglePlay (TI AM6254)
─────────                                                 ──────────────────────
Terminal 3: scripts/run-gdb-board.sh (gdb-multiarch + vmlinux)
   │  "b hello_proc_read"  ($Z0,<addr>,4#xx)
   ▼
Terminal 1: scripts/kgdb-mux.py ◄── /dev/ttyUSB0 (UART) ──► ttyS2 (8250_omap polling)
   ▲                                                           │
   │  "cat /proc/hello_debug"                                  ▼
Terminal 2: picocom (/tmp/beagleplay-console)              kgdboc ◄──► KGDB stub in kernel
                                                                          │
                                                                   patches ARM64 `brk`
                                                                   at hello_proc_read()
```

Project files involved:
- **`kernel/beagleplay-debug.config`**: Enables `CONFIG_KGDB`, `CONFIG_KGDB_SERIAL_CONSOLE`, and `CONFIG_KGDB_KDB`.
- **`scripts/kgdb-mux.py`**: Splits the single `/dev/ttyUSB0` cable into `/tmp/beagleplay-console` (normal text → `picocom`) and `localhost:1235` (checksum-verified `$...#xx` RSP packets → `gdb-multiarch`), so your shell and GDB work simultaneously.
- **`scripts/run-gdb-board.sh`**: Launches `gdb-multiarch` with `build/kernel/vmlinux`, auto-loads `vmlinux-gdb.py` (`lx-ps`, `lx-dmesg`, `lx-symbols`), and connects to `localhost:1235` (or directly to `/dev/ttyUSB0` via `--direct`).

See [Hands-On Kernel Debugging Guide](debugging-guide.md#5-interactive-gdb--kdb-on-physical-beagleplay-kgdb-over-uart) for the step-by-step commands to attach GDB to your running BeaglePlay, and [Section 6](debugging-guide.md#6-hardware-jtag-debugging-on-beagleplay-segger-j-link--openocd) if you plan to use a 1.8V JTAG probe.
