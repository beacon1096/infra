import argparse
import fcntl
import json
import os
from pathlib import Path
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import uuid
import wave


MAX_SECONDS = 120
RATE = 16000


def notify(message, urgency="normal"):
    try:
        subprocess.run(
            ["notify-send", "-a", "语音输入", "-u", urgency, "语音输入", message],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3, check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        pass


def runtime_directory():
    root = Path(os.environ["XDG_RUNTIME_DIR"])
    directory = root / "beacon-voice-input"
    directory.mkdir(mode=0o700, exist_ok=True)
    info = directory.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("unsafe runtime directory")
    return directory


def load_config(path):
    path = Path(path)
    if str(path.resolve()).startswith("/nix/store/"):
        raise ValueError("credentials must be outside the Nix store")
    info = path.stat()
    if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077:
        raise ValueError("configuration must have mode 0600 or 0400")
    config = json.loads(path.read_text())
    if not isinstance(config, dict):
        raise ValueError("invalid configuration")
    for key in ("base_url", "api_key", "model"):
        if not isinstance(config.get(key), str) or not config[key].strip():
            raise ValueError("missing configuration")
    url = urllib.parse.urlsplit(config["base_url"])
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        raise ValueError("base_url must be an HTTPS API base URL")
    config["endpoint"] = config["base_url"].rstrip("/") + "/audio/transcriptions"
    if not isinstance(config.get("language", "zh"), str):
        raise ValueError("invalid language")
    return config


def window_info():
    try:
        result = subprocess.run(
            ["hyprctl", "activewindow", "-j"], capture_output=True,
            text=True, timeout=2, check=True,
        )
        window = json.loads(result.stdout)
        return window if isinstance(window, dict) else {}
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


def window_id(window):
    address = window.get("address")
    return f"{address}:{window['pid']}" if address and window.get("pid") else ""


def active_window():
    return window_id(window_info())


def multipart(config, audio):
    boundary = uuid.uuid4().hex
    fields = {"model": config["model"], "response_format": "json"}
    if config.get("language", "zh"):
        fields["language"] = config.get("language", "zh")
    body = bytearray()
    for name, value in fields.items():
        body.extend(f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode())
    body.extend(f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="speech.wav"\r\nContent-Type: audio/wav\r\n\r\n'.encode())
    body.extend(audio)
    body.extend(f"\r\n--{boundary}--\r\n".encode())
    return boundary, bytes(body)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def transcribe(config, audio):
    boundary, body = multipart(config, audio)
    request = urllib.request.Request(
        config["endpoint"], data=body,
        headers={"Authorization": "Bearer " + config["api_key"],
                 "User-Agent": "beacon-voice-input/1.0", "Accept": "application/json",
                 "Content-Type": "multipart/form-data; boundary=" + boundary},
        method="POST",
    )
    with urllib.request.build_opener(NoRedirect()).open(request, timeout=60) as response:
        data = response.read(1024 * 1024 + 1)
    if len(data) > 1024 * 1024:
        raise ValueError("response too large")
    result = json.loads(data)
    if not isinstance(result, dict) or not isinstance(result.get("text"), str):
        raise ValueError("missing transcription")
    # Newlines must not become Enter presses in a terminal or chat application.
    text = "".join(character for character in result["text"]
                   if character.isspace() or unicodedata.category(character) != "Cc")
    return " ".join(text.split())


def deliver(text, focus):
    if not text:
        notify("未识别到文字。")
        return
    subprocess.run(["wl-copy", "--type", "text/plain;charset=utf-8"], input=text,
                   text=True, timeout=3, check=True, stderr=subprocess.DEVNULL)
    window = window_info()
    if not focus or window_id(window) != focus:
        notify("焦点已改变；识别文字已复制，请手动粘贴。")
        return
    app = window.get("class", "").lower()
    terminal_classes = {
        "foot", "footclient", "kitty", "alacritty", "org.wezfurlong.wezterm",
        "com.mitchellh.ghostty", "org.gnome.terminal", "gnome-terminal-server",
        "konsole", "org.kde.konsole", "xfce4-terminal", "tilix", "com.gexperts.tilix",
        "terminator",
    }
    terminal = app in terminal_classes
    if not app or (not terminal and ("term" in app or app in {"st", "rxvt", "urxvt"})):
        notify("未确认此应用的粘贴快捷键；识别文字已复制，请手动粘贴。")
        return
    command = ["wtype", "-M", "ctrl"]
    if terminal:
        command += ["-M", "shift"]
    command += ["-P", "v", "-p", "v"]
    if terminal:
        command += ["-m", "shift"]
    command += ["-m", "ctrl"]
    try:
        subprocess.run(command, timeout=3, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, check=True)
        notify("已粘贴识别文字；文字保留在剪贴板。")
    except (OSError, subprocess.SubprocessError):
        notify("无法自动粘贴；识别文字已保留在剪贴板，请手动粘贴。")


def worker(config_path, audio_path, focus):
    try:
        config = load_config(config_path)
        audio = Path(audio_path).read_bytes()
        if len(audio) > RATE * 2 * (MAX_SECONDS + 1) + 4096:
            raise ValueError("audio too large")
        deliver(transcribe(config, audio), focus)
        return 0
    except urllib.error.HTTPError as error:
        notify(f"识别服务返回 HTTP {error.code}；请检查模型权限或额度。", "critical")
    except (OSError, ValueError, subprocess.SubprocessError, urllib.error.URLError):
        notify("语音识别或文字输入失败，请检查网络及运行时配置。", "critical")
    return 1


def stop_process(process, sig=signal.SIGTERM, *, process_group=False, timeout=3):
    if process is None:
        return

    def send_signal(value):
        try:
            if process_group:
                os.killpg(process.pid, value)
            else:
                process.send_signal(value)
        except ProcessLookupError:
            pass

    if process_group or process.poll() is None:
        send_signal(sig)
        try:
            process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            send_signal(signal.SIGKILL)
        finally:
            # A worker may exit before its text-delivery child handles SIGTERM.
            if process_group:
                send_signal(signal.SIGKILL)
            process.wait()


class Controller:
    def __init__(self, config_path, directory):
        self.config_path = config_path
        self.directory = directory
        self.recording = None
        self.transcribing = None
        self.audio = None
        self.focus = ""
        self.started = 0

    def clean_audio(self):
        if self.audio:
            self.audio.unlink(missing_ok=True)
            self.audio = None

    def cancel(self):
        stop_process(self.recording)
        stop_process(self.transcribing, process_group=True)
        self.recording = self.transcribing = None
        self.clean_audio()

    def toggle(self):
        if self.transcribing:
            notify("正在识别；如需取消，请运行 voice-input cancel。")
        elif self.recording:
            self.finish_recording()
        else:
            try:
                load_config(self.config_path)
                self.focus = active_window()
                fd, path = tempfile.mkstemp(prefix="recording-", suffix=".wav", dir=self.directory)
                os.close(fd)
                self.audio = Path(path)
                self.recording = subprocess.Popen(
                    ["pw-record", "--rate", str(RATE), "--channels", "1", "--format", "s16",
                     "--sample-count", str(RATE * MAX_SECONDS), str(self.audio)],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                )
                self.started = time.monotonic()
                notify("正在录音；再按一次结束并输入。最长 120 秒。")
            except (OSError, ValueError):
                self.cancel()
                notify("无法开始录音，请检查运行时配置和麦克风。", "critical")

    def finish_recording(self):
        stop_process(self.recording, signal.SIGINT)
        self.recording = None
        try:
            with wave.open(str(self.audio), "rb") as recording:
                if recording.getnframes() == 0:
                    raise ValueError("empty recording")
            self.transcribing = subprocess.Popen(
                [sys.executable, __file__, "transcribe", "--config", self.config_path,
                 "--audio", str(self.audio), "--focus", self.focus],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
            )
            notify("录音结束，正在识别……")
        except (OSError, ValueError, EOFError, wave.Error):
            self.clean_audio()
            notify("没有录到可用音频，请检查麦克风。", "critical")

    def poll(self):
        if self.recording and (self.recording.poll() is not None or time.monotonic() - self.started >= MAX_SECONDS):
            self.finish_recording()
        if self.transcribing and self.transcribing.poll() is not None:
            self.transcribing = None
            self.clean_audio()


def serve(config_path):
    directory = runtime_directory()
    with (directory / "lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        control_path = directory / "control.sock"
        control_path.unlink(missing_ok=True)
        for audio in directory.glob("recording-*.wav"):
            audio.unlink()
        controller = Controller(config_path, directory)
        stopped = False

        def shutdown(*_):
            nonlocal stopped
            stopped = True

        signal.signal(signal.SIGTERM, shutdown)
        signal.signal(signal.SIGINT, shutdown)
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as control:
            control.bind(str(control_path))
            control.settimeout(0.1)
            try:
                while not stopped:
                    try:
                        command = control.recv(32)
                        if command == b"toggle":
                            controller.toggle()
                        elif command == b"cancel":
                            controller.cancel()
                            notify("已取消语音输入。")
                    except TimeoutError:
                        pass
                    controller.poll()
            finally:
                controller.cancel()
                control_path.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["toggle", "cancel", "serve", "transcribe"])
    parser.add_argument("--config")
    parser.add_argument("--audio")
    parser.add_argument("--focus", default="")
    args = parser.parse_args()
    if args.command in ("serve", "transcribe") and not args.config:
        parser.error("--config is required")
    if args.command == "serve":
        serve(args.config)
    elif args.command == "transcribe":
        if not args.audio:
            parser.error("--audio is required")
        return worker(args.config, args.audio, args.focus)
    else:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as control:
                control.sendto(args.command.encode(), str(runtime_directory() / "control.sock"))
        except (OSError, ValueError, KeyError):
            notify("语音输入服务未运行。", "critical")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
