"""Drives the helper program paper_io_host.exe by hand, through its protocol.

For trying a scanner without the Dart client. Examples:

    python tool/host_probe.py list
    python tool/host_probe.py caps "twain:Driver name"
    python tool/host_probe.py scan "twain:Driver name" --source feeder --dpi 300 --mode grayscale
    python tool/host_probe.py scan "wia:..." --driver-ui
    python tool/host_probe.py --virtual scan virtual-duplex --source duplex

The pages go to the folder --out (scan-out by default), the log to the file --log.
The messages are described in docs/protocol.md.
"""
import argparse
import json
import os
import queue
import struct
import subprocess
import sys
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_EXE = os.path.join(ROOT, "host", "src", "PaperIo.Host", "bin", "Debug", "net462", "paper_io_host.exe")


class Host:
    def __init__(self, exe, extra_args):
        self.process = subprocess.Popen([exe] + extra_args, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.responses = queue.Queue()
        self.events = queue.Queue()
        self.next_id = 0
        self.started = time.time()
        threading.Thread(target=self._read, daemon=True).start()

    def _read_exact(self, count):
        data = b""
        while len(data) < count:
            chunk = self.process.stdout.read(count - len(data))
            if not chunk:
                return None
            data += chunk
        return data

    def _read_frame(self):
        header = self._read_exact(5)
        if header is None:
            return None, None
        length, kind = struct.unpack("<IB", header)
        return kind, self._read_exact(length)

    def _read(self):
        while True:
            kind, payload = self._read_frame()
            if kind is None:
                self.responses.put(None)
                self.events.put(None)
                return
            message = json.loads(payload.decode("utf-8"))
            if "event" not in message:
                self.responses.put(message)
            else:
                self.events.put(message)

    def say(self, text):
        print("%7.2fs  %s" % (time.time() - self.started, text), flush=True)

    def call(self, method, params=None, timeout=120):
        self.next_id += 1
        body = json.dumps({"id": self.next_id, "method": method, "params": params or {}}).encode("utf-8")
        self.process.stdin.write(struct.pack("<IB", len(body), 1) + body)
        self.process.stdin.flush()
        try:
            response = self.responses.get(timeout=timeout)
        except queue.Empty:
            self.say("%s: no answer for %d s" % (method, timeout))
            return None
        if response is None:
            self.say("%s: the helper program has ended" % method)
            return None
        if "error" in response:
            self.say("%s: ERROR %s: %s" % (method, response["error"]["category"], response["error"]["message"]))
            return None
        return response["result"]


def main():
    parser = argparse.ArgumentParser(description="Drives paper_io_host.exe by hand")
    parser.add_argument("--exe", default=DEFAULT_EXE, help="path of paper_io_host.exe")
    parser.add_argument("--log", default="host_probe.log", help="log file of the helper program")
    parser.add_argument("--virtual", action="store_true", help="virtual scanners instead of drivers")
    parser.add_argument("--prefer-twain64", action="store_true", help="take the 64-bit TWAIN driver")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("list", help="list the scanners")
    caps = commands.add_parser("caps", help="what a scanner offers")
    caps.add_argument("device")
    scan = commands.add_parser("scan", help="scan")
    scan.add_argument("device")
    scan.add_argument("--source", default="flatbed", choices=["flatbed", "feeder", "duplex"])
    scan.add_argument("--dpi", type=int, default=200)
    scan.add_argument("--mode", default="color", choices=["color", "grayscale", "blackAndWhite"])
    scan.add_argument("--width-mm", type=float, default=210)
    scan.add_argument("--height-mm", type=float, default=297)
    scan.add_argument("--brightness", type=int, default=0)
    scan.add_argument("--contrast", type=int, default=0)
    scan.add_argument("--nearest", action="store_true", help="the nearest resolution instead of a refusal")
    scan.add_argument("--clip", action="store_true", help="clip a page that is too large instead of a refusal")
    scan.add_argument("--driver-ui", action="store_true", help="show the driver's window")
    scan.add_argument("--format", default="png", choices=["png", "jpeg", "tiff", "bmp"])
    scan.add_argument("--out", default="scan-out", help="folder for the pages")
    scan.add_argument("--cancel-after", type=float, help="cancel after this many seconds")
    args = parser.parse_args()

    if not os.path.exists(args.exe):
        sys.exit("%s is missing. Build it: dotnet build host/PaperIo.Host.sln" % args.exe)
    extra = (["--engine=virtual"] if args.virtual else []) + (["--prefer-twain64"] if args.prefer_twain64 else [])
    host = Host(os.path.abspath(args.exe), extra)
    hello = host.call("hello", {"protocolVersion": 1, "logFile": os.path.abspath(args.log),
                                "parentProcessId": os.getpid()})
    if hello is None:
        sys.exit(1)
    host.say("helper program %s, protocol %s" % (hello["hostVersion"], hello["protocolVersion"]))

    if args.command == "list":
        result = host.call("listDevices")
        for device in (result or {}).get("devices", []):
            host.say("[%s] %s   id: %s" % (device["technology"], device["name"], device["id"]))
    elif args.command == "caps":
        result = host.call("getCapabilities", {"deviceId": args.device})
        if result is not None:
            print(json.dumps(result, indent=2, ensure_ascii=False))
    else:
        run_scan(host, args)

    if host.process.poll() is None:
        try:
            host.call("shutdown", timeout=10)
        except OSError:
            # The helper may already be exiting after an unresponsive driver.
            if host.process.wait(timeout=5) != 4:
                raise
    try:
        host.process.wait(timeout=20)
    except subprocess.TimeoutExpired:
        host.say("the helper program has not ended; ending it")
        host.process.kill()


def run_scan(host, args):
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    params = {"deviceId": args.device, "output": {"format": args.format, "directory": out}}
    if args.driver_ui:
        params["useDriverUi"] = True
    else:
        params["settings"] = {
            "paperSource": args.source, "resolution": args.dpi, "colorMode": args.mode,
            "pageSize": {"widthMm": args.width_mm, "heightMm": args.height_mm},
            "brightness": args.brightness, "contrast": args.contrast,
            "unsupportedResolution": "nearest" if args.nearest else "reject",
            "oversizedPage": "clip" if args.clip else "reject",
        }
    started = host.call("startScan", params)
    if started is None:
        return
    scan_id = started["scanId"]
    cancel_at = None if args.cancel_after is None else time.monotonic() + args.cancel_after

    while True:
        # Keep requests serialized. A scan that finishes early leaves no timer writing to a closed pipe.
        if cancel_at is not None and time.monotonic() >= cancel_at:
            host.call("cancelScan", {"scanId": scan_id}, timeout=10)
            cancel_at = None
        try:
            event = host.events.get(timeout=None if cancel_at is None else max(0, cancel_at - time.monotonic()))
        except queue.Empty:
            continue
        if event is None:
            host.say("the helper program ended during the scan")
            return
        name = event["event"]
        if name == "page":
            host.say("page %d: %dx%d px, %g DPI, %s -> %s" % (
                event["index"] + 1, event["width"], event["height"], event["dpiX"], event["colorMode"],
                event["path"]))
        elif name == "finished":
            host.say("scan finished, pages: %d" % event["pageCount"])
            return
        elif name == "error":
            host.say("scan broken off: %s: %s (pages: %d)" % (event["category"], event["message"], event["pageCount"]))
            return


if __name__ == "__main__":
    main()
