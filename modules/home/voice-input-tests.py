import email.parser
import email.policy
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch
import urllib.error
import wave


sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("voice_input", Path(__file__).with_name("voice-input.py"))
voice = importlib.util.module_from_spec(spec)
spec.loader.exec_module(voice)


class TranscriptionHandler(BaseHTTPRequestHandler):
    calls = []

    def log_message(self, *_):
        pass

    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        self.calls.append((self.path, self.headers, data))
        if self.path == "/redirect":
            self.send_response(307)
            self.send_header("Location", "/target")
            self.end_headers()
        else:
            self.send_response(200)
            self.end_headers()
            self.wfile.write(json.dumps({"text": "  登了账号\n有很多处错误\t \x1b"}).encode())


class VoiceInputTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.directory = Path(self.temp.name)
        self.config = self.directory / "config.json"
        self.config.write_text(json.dumps({"base_url": "https://speech.example.invalid/v1",
                                          "api_key": "test-key", "model": "test-asr"}))
        self.config.chmod(0o600)

    def tearDown(self):
        self.temp.cleanup()

    def test_runtime_config_rejects_public_permissions_and_plain_http(self):
        self.assertEqual(voice.load_config(self.config)["endpoint"],
                         "https://speech.example.invalid/v1/audio/transcriptions")
        self.config.chmod(0o644)
        with self.assertRaises(ValueError):
            voice.load_config(self.config)
        self.config.chmod(0o600)
        self.config.write_text(self.config.read_text().replace("https://", "http://"))
        with self.assertRaises(ValueError):
            voice.load_config(self.config)

    def test_real_http_request_and_redirect_do_not_forward_credentials(self):
        TranscriptionHandler.calls = []
        server = ThreadingHTTPServer(("127.0.0.1", 0), TranscriptionHandler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        config = voice.load_config(self.config)
        config["endpoint"] = f"http://127.0.0.1:{server.server_port}/v1/audio/transcriptions"
        audio = b"RIFF\x00\xff\r\nWAVE"
        try:
            self.assertEqual(voice.transcribe(config, audio), "登了账号 有很多处错误")
            path, headers, data = TranscriptionHandler.calls[0]
            self.assertEqual(path, "/v1/audio/transcriptions")
            self.assertEqual(headers["Authorization"], "Bearer test-key")
            self.assertEqual(headers["User-Agent"], "beacon-voice-input/1.0")
            self.assertEqual(headers["Accept"], "application/json")
            message = email.parser.BytesParser(policy=email.policy.default).parsebytes(
                f"Content-Type: {headers['Content-Type']}\r\n\r\n".encode() + data)
            fields = {part.get_param("name", header="content-disposition"): part.get_payload(decode=True)
                      for part in message.iter_parts()}
            self.assertEqual(fields, {"model": b"test-asr", "response_format": b"json",
                                      "language": b"zh", "file": audio})
            config["endpoint"] = f"http://127.0.0.1:{server.server_port}/redirect"
            with self.assertRaises(urllib.error.HTTPError) as error:
                voice.transcribe(config, audio)
            self.assertEqual(error.exception.code, 307)
            self.assertEqual([call[0] for call in TranscriptionHandler.calls],
                             ["/v1/audio/transcriptions", "/redirect"])
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    @patch.object(voice, "notify")
    @patch.object(voice, "window_info", return_value={"address": "other", "pid": 12, "class": "firefox"})
    @patch.object(voice.subprocess, "run")
    def test_focus_change_copies_without_typing(self, run, *_):
        voice.deliver("识别文字", "original:11")
        self.assertEqual(run.call_count, 1)
        self.assertEqual(run.call_args.args[0][0], "wl-copy")
        self.assertEqual(run.call_args.kwargs["input"], "识别文字")

    @patch.object(voice, "notify")
    @patch.object(voice, "window_info", return_value={"address": "original", "pid": 11, "class": "firefox"})
    @patch.object(voice.subprocess, "run", return_value=subprocess.CompletedProcess([], 0))
    def test_mixed_text_only_enters_clipboard_not_ime_key_events(self, run, *_):
        text = "我在 nixos 里用 WPS"
        voice.deliver(text, "original:11")
        self.assertEqual(run.call_count, 2)
        copy, paste = run.call_args_list
        self.assertEqual(copy.args[0][0], "wl-copy")
        self.assertEqual(copy.kwargs["input"], text)
        self.assertEqual(paste.args[0], ["wtype", "-M", "ctrl", "-P", "v", "-p", "v", "-m", "ctrl"])
        self.assertNotIn("input", paste.kwargs)

    @patch.object(voice, "notify")
    @patch.object(voice, "window_info", return_value={"address": "original", "pid": 11, "class": "foot"})
    @patch.object(voice.subprocess, "run", return_value=subprocess.CompletedProcess([], 0))
    def test_terminal_paste_uses_control_shift_v(self, run, *_):
        voice.deliver("我在 nixos 里用 WPS", "original:11")
        self.assertEqual(run.call_args.args[0],
                         ["wtype", "-M", "ctrl", "-M", "shift", "-P", "v", "-p", "v", "-m", "shift", "-m", "ctrl"])

    @patch.object(voice, "notify")
    @patch.object(voice, "window_info", return_value={"address": "original", "pid": 11, "class": "unknown-terminal"})
    @patch.object(voice.subprocess, "run")
    def test_unknown_terminal_only_copies(self, run, *_):
        voice.deliver("我在 nixos 里用 WPS", "original:11")
        self.assertEqual(run.call_count, 1)
        self.assertEqual(run.call_args.args[0][0], "wl-copy")

    @patch.object(voice, "notify")
    @patch.object(voice, "window_info", return_value={"address": "original", "pid": 11, "class": "firefox"})
    def test_paste_failure_and_timeout_leave_copied_text(self, *_):
        for error in (OSError("missing command"), subprocess.TimeoutExpired("wtype", 3)):
            with self.subTest(error=error), patch.object(voice.subprocess, "run") as run:
                run.side_effect = [subprocess.CompletedProcess([], 0), error]
                voice.deliver("我在 nixos 里用 WPS", "original:11")
                copy, paste = run.call_args_list
                self.assertEqual(copy.args[0][0], "wl-copy")
                self.assertEqual(copy.kwargs["input"], "我在 nixos 里用 WPS")
                self.assertEqual(paste.args[0][0], "wtype")

    def start_worker_tree(self, ignore_termination=False):
        child = "import signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); print('ready', flush=True); time.sleep(60)"
        parent = "import signal,subprocess,sys,time; "
        if ignore_termination:
            parent += "signal.signal(signal.SIGTERM, signal.SIG_IGN); "
        parent += f"subprocess.Popen([sys.executable, '-c', {child!r}]); time.sleep(60)"
        worker = subprocess.Popen([sys.executable, "-c", parent], start_new_session=True,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.addCleanup(self.clean_worker_tree, worker)
        self.assertTrue(select.select([worker.stdout], [], [], 5)[0], "child did not start")
        self.assertEqual(worker.stdout.readline(), "ready\n")
        return worker

    def clean_worker_tree(self, worker):
        try:
            os.killpg(worker.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        worker.communicate(timeout=3)

    def test_cancel_stops_children_and_removes_audio(self):
        controller = voice.Controller(str(self.config), self.directory)
        controller.audio = self.directory / "recording-test.wav"
        controller.audio.write_bytes(b"private audio")
        controller.transcribing = self.start_worker_tree()
        worker = controller.transcribing
        controller.cancel()
        worker.communicate(timeout=3)
        self.assertIsNotNone(worker.returncode)
        self.assertFalse((self.directory / "recording-test.wav").exists())
        self.assertIsNone(controller.recording)
        self.assertIsNone(controller.transcribing)

    def test_process_group_timeout_kills_resistant_worker_and_child(self):
        worker = self.start_worker_tree(ignore_termination=True)
        voice.stop_process(worker, process_group=True, timeout=0.05)
        worker.communicate(timeout=3)
        self.assertEqual(worker.returncode, -signal.SIGKILL)

    @patch.object(voice, "notify")
    @patch.object(voice.subprocess, "Popen")
    def test_empty_audio_does_not_start_request(self, popen, _):
        controller = voice.Controller(str(self.config), self.directory)
        controller.audio = self.directory / "recording-test.wav"
        with wave.open(str(controller.audio), "wb") as audio:
            audio.setnchannels(1)
            audio.setsampwidth(2)
            audio.setframerate(16000)
        controller.finish_recording()
        popen.assert_not_called()
        self.assertIsNone(controller.audio)

    @patch.object(voice, "notify")
    @patch.object(voice.subprocess, "Popen")
    def test_busy_toggle_does_not_start_another_recording(self, popen, _):
        controller = voice.Controller(str(self.config), self.directory)
        controller.transcribing = Mock()
        controller.toggle()
        popen.assert_not_called()


if __name__ == "__main__":
    unittest.main()
