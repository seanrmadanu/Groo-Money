import importlib.util
from io import BytesIO
import json
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch


spec = importlib.util.spec_from_file_location("tender_trace", Path(__file__).with_name("tender-trace.py"))
tender_trace = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tender_trace)


def event(launch, time, operation="app.launch"):
    return json.dumps({"launchID": launch, "timestampMs": time, "operation": operation, "phase": "point"}).encode() + b"\n"


class LiveCaptureTests(unittest.TestCase):
    def test_dashboard_resumes_after_device_disconnect_without_launching_tender(self):
        first = event("launch-one", 1)
        repeated = event("launch-one", 2, "ui.screen")
        second = event("launch-two", 3)
        final = event("launch-two", 4, "ledger.save")
        snapshots = iter([
            {},
            {"events.jsonl": first + repeated + repeated},
            subprocess.TimeoutExpired("devicectl", 8),
            {"previous.jsonl": first + repeated + repeated, "events.jsonl": second + final[:-1]},
            {"previous.jsonl": first + repeated + repeated, "events.jsonl": second + final},
            {"previous.jsonl": first + repeated + repeated, "events.jsonl": second + final},
            KeyboardInterrupt(),
        ])

        def copy_device_trace(*args):
            self.assertEqual(args[:5], ("xcrun", "devicectl", "device", "copy", "from"))
            self.assertEqual(args[args.index("--source") + 1], "Library/Caches/TenderTrace")
            snapshot = next(snapshots)
            if isinstance(snapshot, BaseException):
                raise snapshot
            destination = Path(args[args.index("--destination") + 1])
            destination.mkdir()
            for name, data in snapshot.items():
                (destination / name).write_bytes(data)

        with tempfile.TemporaryDirectory() as output, \
                patch("sys.argv", ["tender-trace.py", "--device", "test-iphone", "--terminal", "--output", output]), \
                patch.object(tender_trace, "command", side_effect=copy_device_trace), \
                patch("subprocess.Popen", side_effect=AssertionError("The dashboard attempted to launch Tender")), \
                patch("time.sleep"), patch("builtins.print"):
            tender_trace.main()
            logs = list(Path(output).rglob("trace.jsonl"))
            self.assertEqual(len(logs), 1)
            events = [json.loads(line) for line in logs[0].read_bytes().splitlines()]
            self.assertEqual([(e["launchID"], e["timestampMs"]) for e in events], [
                ("launch-one", 1), ("launch-one", 2), ("launch-one", 2), ("launch-two", 3), ("launch-two", 4),
            ])

    def test_browser_feed_keeps_streaming_across_device_disconnect(self):
        trace = tender_trace.LiveTrace()
        trace.publish('{"launchID":"already-received"}')
        handler = tender_trace.LiveTraceHandler.__new__(tender_trace.LiveTraceHandler)
        handler.headers = {"Last-Event-ID": "1"}
        handler.server = SimpleNamespace(trace=trace)
        handler.connection = Mock()
        handler.send_response = Mock()
        handler.send_header = Mock()
        handler.end_headers = Mock()

        class Stream(BytesIO):
            def flush(self):
                if trace.status == "waiting":
                    trace.set_status("unavailable")
                elif trace.status == "unavailable":
                    trace.publish('{"launchID":"reopened"}')
                    trace.set_status("live")
                else:
                    trace.finish()

        handler.wfile = Stream()
        handler.stream_events()
        feed = handler.wfile.getvalue()
        self.assertNotIn(b"already-received", feed)
        self.assertIn(b'event: capture-status\ndata: "unavailable"', feed)
        self.assertIn(b'id: 2\ndata: {"launchID":"reopened"}', feed)
        self.assertIn(b'event: capture-status\ndata: "live"', feed)


if __name__ == "__main__":
    unittest.main()
