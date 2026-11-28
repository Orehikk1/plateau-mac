"""Recording bridge between SL-SS-GUI in the UTM Windows VM and the real cable.

The VM's COM1 is a QEMU serial port that UTM exposes as a TCP server on the
Mac (127.0.0.1:<port>). This connects to it, opens the FTDI cable at 9600 8N1,
and copies bytes both ways unchanged. Every chunk is logged as one NDJSON line:

    {"t": "2026-10-18T09:12:03.512Z", "dir": "TX", "hex": "52310d", "text": "R1\\r"}

TX is what the original sent to the hardware, RX is what came back. The log
reads directly into win_analyze.py (--bridge).

    python3 -I scripts/serial_bridge.py --vm-port 4555
    python3 -I scripts/serial_bridge.py --vm-port 4555 --no-device   # VM side only, no cable

Without a cable (--no-device) it only logs what the VM writes, which is how the
VM's setup script reports that it has finished.
"""
import argparse
import datetime as dt
import glob
import json
import os
import select
import socket
import sys
import termios
import time

LOG_DIR = os.path.expanduser("~/Documents/SL-SS Mac/bridge")


def open_device(path):
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    iflag, oflag, cflag, lflag = 0, 0, termios.CS8 | termios.CREAD | termios.CLOCAL, 0
    cc = attrs[6]
    cc[termios.VMIN], cc[termios.VTIME] = 0, 0
    termios.tcsetattr(fd, termios.TCSANOW,
                      [iflag, oflag, cflag, lflag, termios.B9600, termios.B9600, cc])
    termios.tcflush(fd, termios.TCIOFLUSH)
    return fd


def connect_vm(port):
    while True:
        try:
            s = socket.create_connection(("127.0.0.1", port), timeout=5)
            s.setblocking(False)
            return s
        except OSError:
            time.sleep(2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vm-port", type=int, required=True)
    ap.add_argument("--device", default="")
    ap.add_argument("--no-device", action="store_true")
    a = ap.parse_args()

    os.makedirs(LOG_DIR, exist_ok=True)
    log_path = os.path.join(LOG_DIR, dt.datetime.now().strftime("bridge-%Y-%m-%d_%H-%M-%S.ndjson"))
    log = open(log_path, "a", buffering=1)

    def record(direction, data):
        log.write(json.dumps({
            "t": dt.datetime.now(dt.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
            "dir": direction, "hex": data.hex(), "text": data.decode("latin1")}) + "\n")

    dev = None
    if not a.no_device:
        path = a.device or next(iter(sorted(glob.glob("/dev/cu.usbserial*"))), "")
        if not path:
            sys.exit("No FTDI cable found (/dev/cu.usbserial*). Use --no-device to run without it.")
        dev = open_device(path)
        print("cable", path, flush=True)

    print("log", log_path, flush=True)
    vm = connect_vm(a.vm_port)
    print("vm connected on port", a.vm_port, flush=True)

    while True:
        fds = [vm] + ([dev] if dev is not None else [])
        ready, _, _ = select.select(fds, [], [], 1.0)
        if vm in ready:
            try:
                data = vm.recv(4096)
            except BlockingIOError:
                data = None
            if data == b"":                      # VM side closed: wait for it to come back
                print("vm disconnected, waiting", flush=True)
                vm.close()
                vm = connect_vm(a.vm_port)
                print("vm reconnected", flush=True)
                continue
            if data:
                record("TX", data)
                if dev is not None:
                    os.write(dev, data)
                else:
                    print("VM:", data.decode("latin1").strip(), flush=True)
        if dev is not None and dev in ready:
            data = os.read(dev, 4096)
            if data:
                record("RX", data)
                vm.sendall(data)


if __name__ == "__main__":
    main()
