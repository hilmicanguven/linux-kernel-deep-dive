#!/usr/bin/env python3
"""
kgdb-mux.py - Zero-dependency UART multiplexer for KGDB + serial console.

Splits a single hardware UART (e.g. /dev/ttyUSB0 at 115200 8N1) into:
  1. A virtual serial console PTY (/tmp/beagleplay-console) for picocom
  2. A TCP GDB server port (localhost:1235) for gdb-multiarch

Valid GDB Remote Serial Protocol (RSP) packets ($...#xx) and ACKs (+/-) are
routed to GDB while all normal U-Boot, kernel printk, shell, and KDB traffic
stays on the console PTY.
"""

import argparse
import errno
import os
import pty
import select
import signal
import socket
import sys
import termios
import time

BAUD_MAP = {
    9600: termios.B9600,
    19200: termios.B19200,
    38400: termios.B38400,
    57600: termios.B57600,
    115200: termios.B115200,
    230400: termios.B230400,
    460800: termios.B460800,
    921600: termios.B921600,
}


def set_raw_termios(fd: int, baud: int | None = None) -> None:
    attrs = termios.tcgetattr(fd)
    # Input flags: raw (no break/parity/strip/NL/XON)
    attrs[0] &= ~(
        termios.IGNBRK
        | termios.BRKINT
        | termios.PARMRK
        | termios.ISTRIP
        | termios.INLCR
        | termios.IGNCR
        | termios.ICRNL
        | termios.IXON
        | termios.IXOFF
        | termios.IXANY
    )
    # Output flags: raw
    attrs[1] &= ~termios.OPOST
    # Local flags: raw (no echo, canonical, signals, exten)
    attrs[3] &= ~(
        termios.ECHO
        | termios.ECHONL
        | termios.ICANON
        | termios.ISIG
        | termios.IEXTEN
    )
    # Control flags: 8N1, receiver enabled, ignore modem lines, no HW flow ctrl
    attrs[2] &= ~(termios.CSIZE | termios.PARENB | termios.CSTOPB)
    attrs[2] |= termios.CS8 | termios.CREAD | termios.CLOCAL
    if hasattr(termios, "CRTSCTS"):
        attrs[2] &= ~termios.CRTSCTS

    if baud is not None:
        bconst = BAUD_MAP.get(baud)
        if bconst is None:
            raise ValueError(f"Unsupported baud rate: {baud}")
        attrs[4] = bconst
        attrs[5] = bconst

    attrs[6][termios.VMIN] = 1
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attrs)


def write_all_nonblock(fd: int, data: bytes) -> None:
    view = memoryview(data)
    written = 0
    while written < len(view):
        try:
            n = os.write(fd, view[written:])
            if n <= 0:
                break
            written += n
        except BlockingIOError:
            _, w, _ = select.select([], [fd], [], 0.2)
            if not w:
                break
        except OSError as exc:
            if exc.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
                continue
            break


def verify_rsp_checksum(packet: bytes) -> bool:
    # packet format: b'$' + payload + b'#' + 2 hex digits
    if len(packet) < 4 or packet[0] != 0x24 or packet[-3] != 0x23:
        return False
    try:
        expected = int(packet[-2:].decode("ascii"), 16)
    except (ValueError, UnicodeDecodeError):
        return False
    computed = sum(packet[1:-3]) & 0xFF
    return computed == expected


class KgdbMux:
    def __init__(
        self,
        serial_dev: str,
        baud: int,
        gdb_host: str,
        gdb_port: int,
        console_link: str,
        verbose: bool = False,
    ) -> None:
        self.serial_dev = serial_dev
        self.baud = baud
        self.gdb_host = gdb_host
        self.gdb_port = gdb_port
        self.console_link = console_link
        self.verbose = verbose

        self.serial_fd = os.open(serial_dev, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        set_raw_termios(self.serial_fd, baud)

        self.pty_master, self.pty_slave = pty.openpty()
        self.pty_name = os.ttyname(self.pty_slave)
        set_raw_termios(self.pty_slave, None)
        os.set_blocking(self.pty_master, False)

        # Create/update convenient symlink for picocom
        try:
            if os.path.islink(self.console_link) or os.path.exists(self.console_link):
                os.unlink(self.console_link)
            os.symlink(self.pty_name, self.console_link)
        except OSError as exc:
            print(f"[mux] Warning: could not create symlink {self.console_link}: {exc}")

        self.server_sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.server_sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.server_sock.bind((gdb_host, gdb_port))
        self.server_sock.listen(1)
        self.server_sock.setblocking(False)

        self.gdb_sock: socket.socket | None = None

        # Demux state (target -> host)
        self.expect_ack = False
        self.in_kgdb_mode = False
        self.resume_pending = False
        self.rsp_buf = bytearray()
        self.rsp_hash_seen = False
        self.rsp_csum_rem = 0
        self.rsp_start_time = 0.0

    def log(self, msg: str) -> None:
        print(f"[mux] {msg}", flush=True)

    def send_console(self, data: bytes) -> None:
        if not data:
            return
        try:
            os.write(self.pty_master, data)
        except OSError as exc:
            if exc.errno not in (errno.EIO, errno.EAGAIN, errno.EWOULDBLOCK):
                self.log(f"console write error: {exc}")

    def send_gdb(self, data: bytes) -> None:
        if not data or self.gdb_sock is None:
            return
        try:
            self.gdb_sock.sendall(data)
            if self.verbose:
                self.log(f"target->gdb: {data!r}")
        except OSError:
            self.close_gdb()

    def close_gdb(self) -> None:
        if self.gdb_sock is not None:
            self.log("GDB disconnected")
            try:
                self.gdb_sock.close()
            except OSError:
                pass
            self.gdb_sock = None
        self.expect_ack = False
        self.in_kgdb_mode = False
        self.resume_pending = False
        if self.rsp_buf:
            self.send_console(bytes(self.rsp_buf))
            self.rsp_buf.clear()
            self.rsp_hash_seen = False
            self.rsp_csum_rem = 0

    def flush_rsp_as_console(self) -> None:
        if self.rsp_buf:
            self.send_console(bytes(self.rsp_buf))
            self.rsp_buf.clear()
        self.rsp_hash_seen = False
        self.rsp_csum_rem = 0

    def handle_target_bytes(self, data: bytes) -> None:
        console_chunk = bytearray()

        for b in data:
            # If currently buffering a candidate RSP packet ($...#xx)
            if self.rsp_buf:
                # Valid RSP packets never contain CR/LF; abort to console if seen
                if b in (0x0A, 0x0D) or len(self.rsp_buf) > 8192:
                    console_chunk.extend(self.rsp_buf)
                    console_chunk.append(b)
                    self.rsp_buf.clear()
                    self.rsp_hash_seen = False
                    self.rsp_csum_rem = 0
                    continue

                self.rsp_buf.append(b)
                self.rsp_start_time = time.monotonic()
                if self.rsp_hash_seen:
                    self.rsp_csum_rem -= 1
                    if self.rsp_csum_rem == 0:
                        pkt = bytes(self.rsp_buf)
                        self.rsp_buf.clear()
                        self.rsp_hash_seen = False
                        if self.gdb_sock is not None and verify_rsp_checksum(pkt):
                            if console_chunk:
                                self.send_console(bytes(console_chunk))
                                console_chunk.clear()
                            self.in_kgdb_mode = True
                            self.send_gdb(pkt)
                        else:
                            console_chunk.extend(pkt)
                elif b == 0x23:  # '#'
                    self.rsp_hash_seen = True
                    self.rsp_csum_rem = 2
                continue

            # Not inside a candidate RSP packet
            if b == 0x24 and self.gdb_sock is not None:  # '$'
                if console_chunk:
                    self.send_console(bytes(console_chunk))
                    console_chunk.clear()
                self.rsp_buf.append(b)
                self.rsp_hash_seen = False
                self.rsp_csum_rem = 0
                self.rsp_start_time = time.monotonic()
                continue

            if b in (0x2B, 0x2D) and self.gdb_sock is not None and (self.expect_ack or self.in_kgdb_mode):
                # '+' or '-' ACK/NACK for GDB
                if console_chunk:
                    self.send_console(bytes(console_chunk))
                    console_chunk.clear()
                self.send_gdb(bytes((b,)))
                self.expect_ack = False
                if self.resume_pending and b == 0x2B:
                    self.in_kgdb_mode = False
                    self.resume_pending = False
                continue

            console_chunk.append(b)

        if console_chunk:
            self.send_console(bytes(console_chunk))

    def handle_gdb_bytes(self, data: bytes) -> None:
        if self.verbose:
            self.log(f"gdb->target: {data!r}")

        # If GDB sends Ctrl-C (0x03) while kernel is running, trigger SysRq-g via BREAK + 'g'
        if data == b"\x03" and not self.in_kgdb_mode:
            self.log("GDB Ctrl-C -> sending serial BREAK + 'g' (SysRq-g)")
            termios.tcsendbreak(self.serial_fd, 0)
            time.sleep(0.05)
            write_all_nonblock(self.serial_fd, b"g")
            self.expect_ack = True
            return

        # Inspect outgoing GDB packet type
        dollar_idx = data.find(b"$")
        if dollar_idx != -1:
            self.expect_ack = True
            self.in_kgdb_mode = True
            if dollar_idx + 1 < len(data):
                cmd = chr(data[dollar_idx + 1])
                if cmd in ("c", "C", "D", "k"):
                    self.resume_pending = True
                elif cmd in ("s", "S"):
                    self.resume_pending = False

        write_all_nonblock(self.serial_fd, data)

    def run(self) -> None:
        self.log(f"Opened {self.serial_dev} @ {self.baud} 8N1")
        self.log(f"Console PTY : {self.pty_name} (symlink: {self.console_link})")
        self.log(f"  -> Terminal 1 (console): picocom -b {self.baud} {self.console_link}")
        self.log(f"GDB TCP port: {self.gdb_host}:{self.gdb_port}")
        self.log(f"  -> Terminal 2 (GDB)    : ./scripts/run-gdb-board.sh")
        self.log("Press Ctrl-C to stop multiplexer.")

        running = True

        def stop_handler(_sig, _frame):
            nonlocal running
            running = False

        signal.signal(signal.SIGINT, stop_handler)
        signal.signal(signal.SIGTERM, stop_handler)

        try:
            while running:
                rlist = [self.serial_fd, self.pty_master, self.server_sock]
                if self.gdb_sock is not None:
                    rlist.append(self.gdb_sock)

                timeout = 0.05 if self.rsp_buf else 0.5
                try:
                    ready, _, _ = select.select(rlist, [], [], timeout)
                except InterruptedError:
                    continue

                # Timeout incomplete candidate '$' packet back to console
                if self.rsp_buf and (time.monotonic() - self.rsp_start_time) > 0.25:
                    self.flush_rsp_as_console()

                if self.serial_fd in ready:
                    try:
                        chunk = os.read(self.serial_fd, 4096)
                        if chunk:
                            self.handle_target_bytes(chunk)
                    except OSError as exc:
                        if exc.errno not in (errno.EAGAIN, errno.EWOULDBLOCK):
                            self.log(f"Serial read error: {exc}")
                            break

                if self.pty_master in ready:
                    try:
                        chunk = os.read(self.pty_master, 4096)
                        if chunk:
                            write_all_nonblock(self.serial_fd, chunk)
                    except OSError as exc:
                        if exc.errno not in (errno.EIO, errno.EAGAIN, errno.EWOULDBLOCK):
                            self.log(f"PTY read error: {exc}")

                if self.server_sock in ready:
                    conn, addr = self.server_sock.accept()
                    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    conn.setblocking(False)
                    if self.gdb_sock is not None:
                        self.log("Replacing existing GDB connection")
                        self.close_gdb()
                    self.gdb_sock = conn
                    self.log(f"GDB connected from {addr[0]}:{addr[1]}")

                if self.gdb_sock is not None and self.gdb_sock in ready:
                    try:
                        chunk = self.gdb_sock.recv(4096)
                        if not chunk:
                            self.close_gdb()
                        else:
                            self.handle_gdb_bytes(chunk)
                    except OSError as exc:
                        if exc.errno not in (errno.EAGAIN, errno.EWOULDBLOCK):
                            self.close_gdb()
        finally:
            self.cleanup()

    def cleanup(self) -> None:
        self.log("Shutting down...")
        self.close_gdb()
        for obj in (self.server_sock,):
            try:
                obj.close()
            except OSError:
                pass
        for fd in (self.pty_master, self.pty_slave, self.serial_fd):
            try:
                os.close(fd)
            except OSError:
                pass
        try:
            if os.path.islink(self.console_link):
                os.unlink(self.console_link)
        except OSError:
            pass


def main() -> int:
    parser = argparse.ArgumentParser(description="KGDB + UART Console Multiplexer")
    parser.add_argument("-d", "--device", default="/dev/ttyUSB0", help="Serial device (default: /dev/ttyUSB0)")
    parser.add_argument("-b", "--baud", type=int, default=115200, help="Baud rate (default: 115200)")
    parser.add_argument("-p", "--port", type=int, default=1235, help="TCP port for GDB (default: 1235)")
    parser.add_argument("--host", default="127.0.0.1", help="Bind host for GDB (default: 127.0.0.1)")
    parser.add_argument("--link", default="/tmp/beagleplay-console", help="Symlink path for console PTY")
    parser.add_argument("-v", "--verbose", action="store_true", help="Log GDB traffic")
    args = parser.parse_args()

    try:
        mux = KgdbMux(args.device, args.baud, args.host, args.port, args.link, args.verbose)
    except OSError as exc:
        print(f"Error opening {args.device}: {exc}", file=sys.stderr)
        print("Tip: close picocom on /dev/ttyUSB0 first before starting kgdb-mux.py.", file=sys.stderr)
        return 1

    mux.run()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
