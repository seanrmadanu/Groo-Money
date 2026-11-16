#!/usr/bin/env python3
"""Watch Tender's Debug trace in a live Mac timeline and JSONL log."""

import argparse
import json
import subprocess
import tempfile
import time
from collections import Counter
from contextlib import contextmanager
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Condition, Thread


APP_ID = "com.sean.tender"
TRACE_DIRECTORY = "Library/Caches/TenderTrace"
TRACE_FILES = ("previous.jsonl", "events.jsonl")
POLL_SECONDS = 3
RETRY_SECONDS = 5
IDLE_SECONDS = 12
WINDOW_SIZE = 5000
DEFAULT_OUTPUT = Path(__file__).resolve().parents[1] / "build" / "tender-trace"
EVENT_FIELDS = (
    "timestampMs", "launchID", "operation", "phase", "spanID", "outcome",
    "durationMs", "httpStatus", "networkError", "source", "line",
)


def command(*args):
    return subprocess.run(args, check=True, text=True, capture_output=True, timeout=35).stdout


def connected_phone(directory):
    inventory = directory / "devices.json"
    command("xcrun", "devicectl", "list", "devices", "--timeout", "12", "--json-output", str(inventory))
    devices = json.loads(inventory.read_text())["result"]["devices"]
    phones = [device for device in devices
              if device.get("hardwareProperties", {}).get("deviceType") == "iPhone"
              and device.get("deviceProperties", {}).get("bootState") == "booted"
              and device.get("connectionProperties", {}).get("pairingState") == "paired"]
    if len(phones) != 1:
        raise ValueError("Connect and unlock one iPhone, or select it with --device NAME_OR_ID.")
    return phones[0]["identifier"]


def trace_source(device, simulator, staging):
    selected_phone = device

    @contextmanager
    def snapshot():
        nonlocal selected_phone
        if simulator:
            container = command("xcrun", "simctl", "get_app_container", simulator, APP_ID, "data").strip()
            yield Path(container) / TRACE_DIRECTORY
            return

        try:
            if selected_phone is None:
                selected_phone = connected_phone(staging)
            with tempfile.TemporaryDirectory(dir=staging) as transfer:
                destination = Path(transfer) / "TenderTrace"
                command("xcrun", "devicectl", "device", "copy", "from", "--device", selected_phone,
                        "--domain-type", "appDataContainer", "--domain-identifier", APP_ID,
                        "--source", TRACE_DIRECTORY, "--destination", str(destination), "--timeout", "8")
                nested = destination / "TenderTrace"
                yield nested if nested.is_dir() else destination
        except (OSError, ValueError, KeyError, subprocess.SubprocessError):
            selected_phone = device
            raise

    return snapshot


def decode_event(raw):
    event = json.loads(raw)
    if not isinstance(event, dict) or type(event.get("timestampMs")) is not int:
        raise ValueError("Missing timestamp")
    if not isinstance(event.get("operation"), str) or event.get("phase") not in ("point", "start", "end"):
        raise ValueError("Unknown event")
    return {key: event[key] for key in EVENT_FIELDS if key in event}


def load_events(path):
    paths = [path] if path.is_file() else [
        file for name in TRACE_FILES for file in sorted(path.rglob(name))
    ]
    if not paths:
        raise ValueError("No Tender trace was found. Run the updated Debug build, use Tender, then capture again.")
    events, ignored = [], 0
    for file in paths:
        for line in file.read_bytes().splitlines():
            try:
                events.append(decode_event(line))
            except (ValueError, UnicodeDecodeError):
                ignored += 1
    if not events:
        raise ValueError("The capture contains no complete trace entries. Use Tender and capture again.")
    return sorted(events, key=lambda event: event["timestampMs"]), ignored


class TraceSnapshot:
    def __init__(self):
        self.last_files = ()
        self.last_lines = Counter()
        self.earlier_lines = Counter()

    def read(self, directory):
        files = []
        for name in TRACE_FILES:
            try:
                files.append((directory / name).read_bytes())
            except FileNotFoundError:
                files.append(b"")
        previous, current = files
        # A copy can overlap a rotation and pick up the same file twice.
        if previous and current and previous.startswith(current):
            current = b""
        elif previous and current.startswith(previous):
            previous = b""
        files = (previous, current)
        if not any(files) or files == self.last_files:
            return []

        events = []
        observed = Counter()
        for content in files:
            for line in content.split(b"\n")[:-1]:
                observed[line] += 1
                # Compare occurrences so two identical events in the same millisecond both survive.
                if observed[line] <= max(self.last_lines[line], self.earlier_lines[line]):
                    continue
                try:
                    events.append(decode_event(line))
                except (ValueError, UnicodeDecodeError):
                    pass
        self.last_files = files
        self.earlier_lines, self.last_lines = self.last_lines, observed
        return events


def timeline_html(events, ignored=0, live=False):
    data = json.dumps({"events": events, "ignored": ignored, "live": live, "windowSize": WINDOW_SIZE}, separators=(",", ":"))
    data = data.replace("&", "\\u0026").replace("<", "\\u003c").replace(">", "\\u003e")
    template = Path(__file__).with_name("tender-trace.html").read_text(encoding="utf-8")
    return template.replace("__TENDER_TRACE_DATA__", data)


def build_report(events, ignored, output):
    output.mkdir(parents=True, exist_ok=True)
    trace = output / "trace.jsonl"
    with trace.open("w", encoding="utf-8") as stream:
        for event in events:
            stream.write(json.dumps(event, separators=(",", ":")) + "\n")
    report = output / "index.html"
    report.write_text(timeline_html(events, ignored), encoding="utf-8")
    return trace, report


class LiveTrace:
    def __init__(self):
        self.condition = Condition()
        self.events = {}
        self.sequence = 0
        self.status = "waiting"
        self.status_version = 0
        self.finished = False

    def publish(self, event):
        with self.condition:
            self.sequence += 1
            self.events[self.sequence] = event
            self.events.pop(self.sequence - WINDOW_SIZE, None)
            self.condition.notify_all()

    def set_status(self, status):
        with self.condition:
            if self.status != status:
                self.status = status
                self.status_version += 1
                self.condition.notify_all()

    def read_after(self, cursor, status_version):
        with self.condition:
            self.condition.wait_for(
                lambda: self.sequence > cursor or self.status_version != status_version or self.finished, timeout=10
            )
            first = max(cursor + 1, self.sequence - len(self.events) + 1)
            events = [(seq, self.events[seq]) for seq in range(first, self.sequence + 1)]
            return events, self.status, self.status_version, self.finished

    def finish(self):
        with self.condition:
            self.finished = True
            self.condition.notify_all()


class LiveTraceHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}":
            self.send_error(403)
        elif self.path == "/events":
            self.stream_events()
        elif self.path == "/":
            page = self.server.page
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(page)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Frame-Options", "DENY")
            self.end_headers()
            self.wfile.write(page)
        else:
            self.send_error(404)

    def log_message(self, *args):
        pass

    def stream_events(self):
        try:
            cursor = max(0, int(self.headers.get("Last-Event-ID", "0")))
        except ValueError:
            self.send_error(400)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.connection.settimeout(15)
        status_version = -1
        try:
            while True:
                events, status, version, finished = self.server.trace.read_after(cursor, status_version)
                for cursor, payload in events:
                    self.wfile.write(f"id: {cursor}\ndata: {payload}\n\n".encode("utf-8"))
                if version != status_version:
                    self.wfile.write(f"event: capture-status\ndata: {json.dumps(status)}\n\n".encode("utf-8"))
                    status_version = version
                if finished:
                    self.wfile.write(b"event: finished\ndata: {}\n\n")
                elif not events:
                    self.wfile.write(b": waiting\n\n")
                self.wfile.flush()
                if finished:
                    return
        except (ConnectionError, TimeoutError):
            return


@contextmanager
def live_view(trace, terminal):
    if terminal:
        yield None
        return
    try:
        server = ThreadingHTTPServer(("127.0.0.1", 0), LiveTraceHandler)
    except OSError:
        print("The browser viewer couldn't start. Events will stream in this Terminal.", flush=True)
        yield None
        return
    with server:
        server.trace = trace
        server.page = timeline_html([], live=True).encode("utf-8")
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}/"
        finally:
            trace.finish()
            server.shutdown()
            worker.join()


def publish_events(events, stream, trace, terminal):
    for event in events:
        payload = json.dumps(event, separators=(",", ":"))
        stream.write(payload + "\n")
        trace.publish(payload)
        if terminal:
            timestamp = datetime.fromtimestamp(event["timestampMs"] / 1000).strftime("%H:%M:%S.%f")[:-3]
            duration = event.get("durationMs")
            code = event.get("httpStatus", event.get("networkError"))
            parts = [timestamp, event["operation"], event["phase"], event.get("outcome"),
                     f"{duration:.1f} ms" if isinstance(duration, (int, float)) else None,
                     f"code {code}" if code is not None else None]
            print("  ".join(part for part in parts if part), flush=True)


def run_live(snapshot, output, open_browser, terminal):
    output.mkdir(parents=True, exist_ok=True)
    capture = Path(tempfile.mkdtemp(prefix=datetime.now().strftime("live-%Y%m%d-%H%M%S-"), dir=output))
    log = capture / "trace.jsonl"
    trace = LiveTrace()
    with live_view(trace, terminal) as url, log.open("w", encoding="utf-8", buffering=1) as stream:
        if url:
            print(f"Live timeline  {url}", flush=True)
        print(f"Raw trace      {log.resolve()}", flush=True)
        print("Open Tender normally on your device. This dashboard keeps watching until you press Control-C.", flush=True)
        if url and open_browser:
            try:
                command("open", url)
            except (OSError, subprocess.SubprocessError):
                print(f"Open {url} in your browser to watch this session.", flush=True)

        reader = TraceSnapshot()
        last_event = None
        try:
            while True:
                try:
                    with snapshot() as directory:
                        events = reader.read(directory)
                except (OSError, ValueError, KeyError, subprocess.SubprocessError):
                    if trace.status != "unavailable":
                        print("Waiting for the device trace. Keep your iPhone paired with Xcode and open Tender's Debug build.", flush=True)
                    trace.set_status("unavailable")
                    time.sleep(RETRY_SECONDS)
                    continue
                if events:
                    if not trace.sequence and url:
                        print("Receiving Tender trace events.", flush=True)
                    publish_events(events, stream, trace, terminal=url is None)
                    last_event = time.monotonic()
                if last_event is None:
                    trace.set_status("waiting")
                elif time.monotonic() - last_event < IDLE_SECONDS:
                    trace.set_status("live")
                else:
                    trace.set_status("watching")
                time.sleep(POLL_SECONDS)
        except KeyboardInterrupt:
            print(f"Capture stopped. {trace.sequence:,} events saved.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--device", help="Xcode device name or identifier. Defaults to the single connected iPhone.")
    source.add_argument("--simulator", nargs="?", const="booted", help="Stream from a simulator.")
    source.add_argument("--from", dest="existing", type=Path, help="Read a trace directory or JSONL file on this Mac.")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--open", action="store_true", help="Open the timeline in your browser.")
    parser.add_argument("--terminal", action="store_true", help="Show the live feed in Terminal.")
    args = parser.parse_args()
    try:
        if not args.existing:
            with tempfile.TemporaryDirectory(prefix="tender-trace-") as staging:
                run_live(trace_source(args.device, args.simulator, Path(staging)), args.output, args.open, args.terminal)
            return
        events, ignored = load_events(args.existing)
        trace, report = build_report(events, ignored, args.output)
        print(f"Captured {len(events):,} events.")
        print(f"Timeline  {report.resolve()}")
        print(f"Raw trace {trace.resolve()}")
        if ignored:
            print(f"Skipped {ignored:,} incomplete or unreadable entries.")
        if args.open:
            command("open", str(report.resolve()))
    except subprocess.CalledProcessError as error:
        detail = error.stderr.strip() or error.stdout.strip()
        parser.exit(1, f"Capture failed. Open Tender's updated Debug build on an unlocked device paired in Xcode.\n{detail}\n")
    except subprocess.TimeoutExpired:
        parser.exit(1, "Device access timed out. Check the iPhone connection in Xcode and capture again.\n")
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
