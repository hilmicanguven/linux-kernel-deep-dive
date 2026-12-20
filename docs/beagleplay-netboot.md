# BeaglePlay Network Boot Guide (TFTP + NFS)

This guide explains how to boot your newly built **mainline Linux 6.12 LTS** kernel and `k3-am625-beagleplay.dtb` directly on your physical **BeaglePlay (TI AM6254)** over Ethernet using **TFTP** (for kernel + DTB) and **NFS** (for the root filesystem).

This gives you an ultra-fast **edit -> compile -> reboot -> test** cycle without touching the SD card.

> **Path convention:** Run host commands from the root of your `linux-kernel-deep-dive` repository. Anywhere `/path/to/linux-kernel-deep-dive` appears (such as in U-Boot `nfsdir`), replace it with the absolute path to your local clone (for example, `/home/<user>/linux-kernel-deep-dive`).

---

## 1. Hardware Connections

1. **UART Serial Debug Console (Required for U-Boot & early boot logs):**
   - Connect a **3.3V USB-to-TTL serial adapter** to BeaglePlay's 3-pin **DEBUG UART** header (located next to the Ethernet/USB area, labeled `GND`, `RX`, `TX`):
     - Adapter `GND` -> BeaglePlay `GND`
     - Adapter `TX`  -> BeaglePlay `RX`
     - Adapter `RX`  -> BeaglePlay `TX`
   - Open the serial console on your Ubuntu PC (usually `/dev/ttyUSB0`, 115200 8N1):
     ```bash
     picocom -b 115200 /dev/ttyUSB0
     ```
     *(Exit `picocom` with `Ctrl-A` then `Ctrl-X`. If you plan to use KGDB over UART, connect `picocom` through `scripts/kgdb-mux.py` instead — see [Hands-On Kernel Debugging Guide](debugging-guide.md#5-interactive-gdb--kdb-on-physical-beagleplay-kgdb-over-uart).)*
2. **Ethernet (choose one topology):**
   - **Option A — Direct cable to Ubuntu PC (static IP, recommended for isolated lab work):** Connect BeaglePlay's Gigabit RJ45 port directly to your PC's Ethernet port and assign your PC Ethernet interface a static IP such as `192.168.10.1/24` (via NetworkManager or `sudo ip addr add 192.168.10.1/24 dev <eth_iface>`).
   - **Option B — Router / Switch (DHCP):** Connect BeaglePlay's Gigabit RJ45 port to the same LAN router/switch as your Ubuntu PC.
3. **Power:**
   - Power BeaglePlay via USB-C (5V/3A recommended).

---

## 2. Configure TFTP & NFS on Your Ubuntu PC (One-Time Setup)

Run the helper script with `sudo`, passing the subnet that matches your Ethernet topology:
- Direct static Ethernet (`192.168.10.1` ↔ `192.168.10.2`):
  ```bash
  sudo ./scripts/setup-tftp-nfs.sh 192.168.10.0/24
  ```
- Router / LAN subnet (e.g. `192.168.1.0/24`, or `*` to allow any local client):
  ```bash
  sudo ./scripts/setup-tftp-nfs.sh 192.168.1.0/24
  ```

This configures:
- **TFTP root (`tftpd-hpa`):** `<PROJECT_DIR>/tftpboot`
- **NFS export (`nfs-kernel-server`):** `<PROJECT_DIR>/nfsroot`

If Ubuntu's `ufw` firewall is enabled, allow TFTP (UDP 69) and NFS (TCP/UDP 2049, 111) on your chosen subnet (replace `192.168.10.0/24` if using a different LAN subnet):
```bash
sudo ufw allow from 192.168.10.0/24 to any port 69 proto udp
sudo ufw allow from 192.168.10.0/24 to any port nfs
```

### Verify Your PC's IP Address
```bash
ip -br -4 addr show
```
Note your PC's IP on the interface connected to BeaglePlay (for example `192.168.10.1` for a direct cable, or `<HOST_IP>` on a LAN router).

---

## 3. Deploy Built Kernel, DTB, and Modules to TFTP + NFS

Whenever you rebuild the kernel, DTB, or a module, run:
```bash
./scripts/deploy-netboot.sh
```
This copies:
- `Image`, `Image.gz`, and `k3-am625-beagleplay.dtb` -> `tftpboot/`
- All in-tree modules (`modules_install`) + custom `.ko` modules (`modules/*/*.ko`) -> `nfsroot/`

---

## 4. Boot BeaglePlay via U-Boot (TFTP + NFS)

1. Power on or reset BeaglePlay while watching `picocom`.
2. Press any key immediately when U-Boot prints `Hit any key to stop autoboot:` to drop to the `=>` prompt.
3. Choose the setup matching your Ethernet connection below.

### Option A: Direct Static Ethernet (`192.168.10.2` ↔ `192.168.10.1`) — Saved `run netboot` Helper

Define this reusable `netboot` helper once at the U-Boot `=>` prompt (replace `/path/to/linux-kernel-deep-dive/nfsroot` with your actual `nfsroot` path):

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

Optional — verify the expanded `bootargs` before booting:
```text
run set_nfsarg set_iparg set_bootargs
printenv bootargs
```

Boot Linux anytime with a single command:
```text
run netboot
```

Notes:
- Single quotes (`'...'`) keep `${serverip}`, `${ipaddr}`, `${netmask}`, and `${nfsdir}` unexpanded inside the macros, so if you change any of those variables later (`setenv ipaddr ...; saveenv`), `run netboot` automatically picks up the new values.
- Using `&&` ensures U-Boot aborts if either `tftp` transfer fails instead of jumping to invalid RAM.
- If your stock BeaglePlay U-Boot was built with `CONFIG_ENV_IS_NOWHERE` (so `saveenv` prints `Unknown command` or `not possible`), the commands still work for the current session, or you can persist them via a `uEnv.txt` / TFTP `boot.scr` script.

### Option B: Router / Switch with DHCP

If BeaglePlay and your Ubuntu PC are connected through a router/switch providing DHCP (replace `<HOST_IP>` and `/path/to/linux-kernel-deep-dive/nfsroot`):

```text
setenv autoload no
dhcp
setenv serverip <HOST_IP>
setenv nfsdir /path/to/linux-kernel-deep-dive/nfsroot

setenv bootargs "console=ttyS2,115200n8 earlycon=ns16550a,mmio32,0x02800000 root=/dev/nfs nfsroot=${serverip}:${nfsdir},v3,tcp ip=dhcp rw nokaslr"

tftp ${kernel_addr_r} Image
tftp ${fdt_addr_r} k3-am625-beagleplay.dtb
booti ${kernel_addr_r} - ${fdt_addr_r}
```

---

## 5. Detailed Breakdown: U-Boot Variables, `bootargs`, Memory Map, and `booti`

Understanding every piece of the boot sequence helps enormously when debugging early boot failures or adapting the setup for other ARM64 boards.

### Part 1: Building `bootargs` (Kernel Command Line)

- `setenv <name> <value>` creates or updates a variable in U-Boot's RAM environment (changes are lost on reboot unless persisted with `saveenv`).
- **Double quotes (`"..."`)** keep spaces inside one value while expanding `${...}` variables **immediately**.
- **Single quotes (`'...'`)** keep `${...}` **literal** so they expand later when the macro is invoked with `run` (which is why the saved `netboot` macros above use single quotes).
- `bootargs` is a special variable: right before starting Linux, U-Boot writes `bootargs` into the Device Tree's `/chosen/bootargs` node in RAM so the kernel receives it as its command line. After booting, you can inspect the exact command line Linux received with `cat /proc/cmdline`.
- Helper variables (`nfsdir`, `conarg`, `iparg`, etc.) keep individual U-Boot commands short so lines do not wrap or get truncated in serial terminals.
- `printenv bootargs` displays the final expanded string so you can verify there are no typos before booting.

### Part 2: Every Parameter Inside `bootargs`

1. **`console=ttyS2,115200n8`**
   - Attaches the kernel's main console (`printk` logs and `/dev/console` for `/sbin/init` and your interactive shell) to `ttyS2` at `115200` baud, No parity, 8 data bits (`115200n8`).
   - **Why `ttyS2`?** In `kernel/linux/arch/arm64/boot/dts/ti/k3-am625-beagleplay.dts` (`aliases` / `chosen`), `serial2` is aliased to `main_uart0` — the 3-pin DEBUG UART header wired to your USB-to-TTL adapter.

2. **`earlycon=ns16550a,mmio32,0x02800000`**
   - Enables an early boot console right after `start_kernel()`, before the Device Tree is parsed and before the full `8250_omap` UART driver loads.
   - `ns16550a`: 16550A-compatible UART register layout.
   - `mmio32`: 32-bit memory-mapped I/O register accesses.
   - `0x02800000`: Physical base address of `MAIN_UART0` on the TI AM625 SoC.
   - **Why it matters:** If the kernel crashes 50 milliseconds into boot, you still see the panic trace instead of a blank screen.

3. **`root=/dev/nfs`**
   - Tells the kernel's VFS not to mount a local block device (such as eMMC `/dev/mmcblk0p2` or an SD card), and instead mount `/` over the network via NFS (`CONFIG_ROOT_NFS=y`).

4. **`nfsroot=${serverip}:/path/to/linux-kernel-deep-dive/nfsroot,v3,tcp`**
   - `${serverip}:<path>`: Your Ubuntu PC's IP and the directory exported in `/etc/exports`.
   - `v3`: Uses NFSv3 (simpler, faster, avoids NFSv4 UID/GID domain-mapping issues on a minimal BusyBox rootfs).
   - `tcp`: Uses TCP transport (reliable and required because our kernel enables `CONFIG_NFS_DISABLE_UDP_SUPPORT=y`).

5. **`ip=${ipaddr}:${serverip}::${netmask}:beagleplay:eth0:off`** *(or `ip=dhcp` on a DHCP LAN)*
   - Even though U-Boot configured Ethernet to download `Image`, U-Boot disappears once Linux starts. The Linux kernel must initialize the Ethernet hardware itself (`ti-am65-cpsw-nuss`) and assign an IP before it can mount NFS.
   - The kernel's `CONFIG_IP_PNP` format is `ip=<client-ip>:<server-ip>:<gw-ip>:<netmask>:<hostname>:<device>:<autoconf>`:
     - `<client-ip>` = `${ipaddr}` (BeaglePlay, e.g. `192.168.10.2`)
     - `<server-ip>` = `${serverip}` (Ubuntu PC, e.g. `192.168.10.1`)
     - `<gw-ip>` = empty (direct cable — no router/gateway)
     - `<netmask>` = `255.255.255.0`
     - `<hostname>` = `beagleplay`
     - `<device>` = `eth0` (BeaglePlay's Gigabit RJ45 port, `cpsw_port1`)
     - `<autoconf>` = `off` (apply this static IP immediately without waiting for DHCP)

6. **`rw`**
   - Mounts the NFS root filesystem read-write (the kernel default is read-only `ro`).

7. **`nokaslr`**
   - Disables Kernel Address Space Layout Randomization so runtime kernel addresses in crash traces, `/proc/kallsyms`, `ftrace`, `addr2line`, and KGDB match the exact symbol addresses in `build/kernel/vmlinux`.

### Part 3: Loading Kernel & Device Tree into RAM via TFTP

```text
tftp 0x82000000 Image
tftp 0x88000000 k3-am625-beagleplay.dtb
```

- `tftp 0x82000000 Image` downloads the uncompressed ARM64 kernel (`tftpboot/Image`, ~55 MB) from `${serverip}` over UDP port 69 into BeaglePlay's DDR RAM starting at physical address `0x82000000`.
- `tftp 0x88000000 k3-am625-beagleplay.dtb` downloads BeaglePlay's Device Tree Blob (`tftpboot/k3-am625-beagleplay.dtb`, ~56 KB) into DDR RAM at `0x88000000`. Unlike x86 PCs (which discover hardware via BIOS/ACPI), ARM64 boards rely on this DTB to tell Linux what hardware exists and where its registers, clocks, pins, and interrupts live.

#### Why These Exact RAM Addresses? (BeaglePlay 2 GB DDR Memory Map)

BeaglePlay's 2 GB DDR RAM begins at physical address `0x80000000` (`memory@80000000` in `k3-am625-beagleplay.dts`):

```text
0x80000000 ┌─────────────────────────────┐ Base of DDR RAM (first 32 MB kept free)
0x82000000 ├─────────────────────────────┤ Image (~55 MB, ends ~0x85700000)
0x88000000 ├─────────────────────────────┤ k3-am625-beagleplay.dtb (~56 KB)
           │  ... free RAM ...           │
0x9CA00000 ├─────────────────────────────┤ Reserved memory (ramoops, R5F DMA, TF-A, OP-TEE)
```

Neither image overlaps the other or the firmware reserved regions (`ramoops@9ca00000`, `r5f-dma-memory@9db00000`, `tfa@9e780000`, `optee@9e800000`) defined in `kernel/linux/arch/arm64/boot/dts/ti/k3-am625-beagleplay.dts`.

### Part 4: Handing Control to Linux (`booti`)

```text
booti 0x82000000 - 0x88000000
```

- `booti` means **"boot ARM64 `Image`"** (32-bit ARM uses `bootz` for `zImage`; legacy `uImage` uses `bootm`).
- The 3 arguments are `booti <kernel_addr> <initrd_addr> <dtb_addr>`:
  1. `0x82000000` — RAM address where `Image` was loaded.
  2. `-` — no initramfs/initrd, because Linux mounts `nfsroot/` directly over NFS.
  3. `0x88000000` — RAM address where `k3-am625-beagleplay.dtb` was loaded.
- **What happens when you press Enter:**
  1. U-Boot validates the ARM64 kernel header and DTB header.
  2. U-Boot patches the DTB in RAM (inserting `/chosen/bootargs`, DRAM size, Ethernet MAC address, etc.).
  3. U-Boot disables interrupts and caches, places the DTB's physical address into CPU register `x0` (the ARM64 Linux boot protocol), and jumps to `Image` (`arch/arm64/kernel/head.S` -> `start_kernel()`).
  4. Linux initializes the Cortex-A53 cores, prints early logs to `ttyS2`, brings up `eth0` with your configured IP, mounts your Ubuntu PC's `nfsroot/` as `/`, and executes `/sbin/init` (PID 1), which mounts `/proc`, `/sys`, `/dev`, `/sys/kernel/debug` and spawns your interactive BusyBox shell (`setsid cttyhack /bin/sh` with working `Ctrl-C` and job control).

---

## 6. Fast Edit-Build-Test Cycle

1. Edit a driver, core kernel file, or `modules/hello_debug/hello_debug.c` on your Ubuntu PC.
2. Rebuild:
   - **Module only (~1 second):**
     ```bash
     make -C modules/hello_debug
     ```
   - **Core kernel only (fast incremental):**
     ```bash
     ./scripts/build-kernel.sh --fast
     ```
   - **Full incremental kernel + DTB + modules:**
     ```bash
     ./scripts/build-kernel.sh
     ```
3. Deploy to TFTP + NFS:
   ```bash
   ./scripts/deploy-netboot.sh
   ```
4. Test on BeaglePlay:
   - **For a module change:** no reboot needed! Just run:
     ```sh
     rmmod hello_debug
     insmod /root/modules/hello_debug.ko
     ```
   - **For a kernel or DTB change:** run `reboot` on BeaglePlay, stop U-Boot autoboot, and run `run netboot`.

---

## 7. Troubleshooting Notes

- **TFTP timeout (`T T T`):** Check `systemctl status tftpd-hpa`, confirm `serverip` matches your PC's IP (`ip -br -4 addr show`), check firewall rules (`sudo ufw status`), and verify `ls -la tftpboot/`.
- **Kernel hangs at `Waiting for root device /dev/nfs`:** Check `exportfs -v` on your PC, verify the `nfsroot=` path and `,v3,tcp` options, ensure your subnet matches `/etc/exports`, and confirm `eth0` link is up.
- **No console output after `Starting kernel ...`:** Confirm `console=ttyS2,115200n8 earlycon=ns16550a,mmio32,0x02800000` (BeaglePlay's debug UART is `ttyS2`, base `0x02800000`) and that `k3-am625-beagleplay.dtb` loaded without errors.
- **Want a full Debian rootfs over NFS later?** You can extract an official BeaglePlay Debian image's root partition into `nfsroot/` (or build one with `debootstrap --arch=arm64`) and keep booting the exact same mainline kernel over TFTP!
