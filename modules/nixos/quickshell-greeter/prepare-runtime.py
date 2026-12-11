#!/usr/bin/env python3
"""Prepare runtime metadata (users, sessions, cache) for quickshell-greeter."""

from __future__ import annotations

import json
import os
import pwd
import shlex
import sys
from pathlib import Path


def discover_users(default_user: str = "") -> list[str]:
    candidates: list[tuple[int, str]] = []
    for entry in pwd.getpwall():
        if not (1000 <= entry.pw_uid < 65534):
            continue
        shell = entry.pw_shell or ""
        if shell.endswith("/nologin") or shell.endswith("/false") or shell == "":
            continue
        candidates.append((entry.pw_uid, entry.pw_name))
    candidates.sort(key=lambda item: (item[1] != default_user, item[0], item[1]))
    return [name for _, name in candidates]


def is_executable(program: str) -> bool:
    if not program:
        return True
    if os.path.isabs(program):
        return os.path.isfile(program) and os.access(program, os.X_OK)
    for directory in os.environ.get("PATH", "").split(":"):
        candidate = os.path.join(directory, program)
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return True
    return False


def parse_desktop_file(path: Path, is_x11: bool) -> dict | None:
    in_entry = False
    name = ""
    exec_line = ""
    try_exec = ""
    hidden = False
    no_display = False

    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return None

    for raw in lines:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            in_entry = line == "[Desktop Entry]"
            continue
        if not in_entry or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if key == "Name" and not name:
            name = value
        elif key == "Exec" and not exec_line:
            exec_line = value
        elif key == "TryExec" and not try_exec:
            try_exec = value
        elif key == "Hidden":
            hidden = value.lower() == "true"
        elif key == "NoDisplay":
            no_display = value.lower() == "true"

    if hidden or no_display or not name or not exec_line:
        return None
    if try_exec and not is_executable(try_exec):
        return None

    try:
        tokens = [
            tok
            for tok in shlex.split(exec_line)
            if tok not in {"%f", "%F", "%u", "%U", "%d", "%D", "%n", "%N", "%i", "%c", "%k", "%v", "%m"}
        ]
    except ValueError:
        tokens = exec_line.split()

    if not tokens:
        return None

    cmd = ["startx", "/usr/bin/env", *tokens] if is_x11 else tokens
    return {
        "id": f"{'x11' if is_x11 else 'wayland'}:{exec_line}",
        "name": name,
        "exec": exec_line,
        "cmd": cmd,
        "isX11": is_x11,
    }


def discover_sessions(session_dirs: list[dict], default_session: str) -> list[dict]:
    seen: set[tuple[str, bool]] = set()
    sessions: list[dict] = []
    for entry in session_dirs:
        directory = Path(entry["path"])
        is_x11 = bool(entry.get("isX11", False))
        if not directory.is_dir():
            continue
        for desktop_file in sorted(directory.glob("*.desktop")):
            parsed = parse_desktop_file(desktop_file, is_x11=is_x11)
            if not parsed:
                continue
            dedup_key = (parsed["name"], is_x11)
            if dedup_key in seen:
                continue
            seen.add(dedup_key)
            sessions.append(parsed)

    sessions.sort(key=lambda item: (item["name"] != default_session, item["isX11"], item["name"].lower()))
    return sessions


def load_cache(cache_path: Path) -> dict:
    try:
        data = json.loads(cache_path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return data
    except (OSError, ValueError):
        pass
    return {}


def main() -> int:
    if len(sys.argv) != 4:
        sys.stderr.write("usage: prepare-runtime.py <config.json> <cache.json> <output.json>\n")
        return 2

    config_path = Path(sys.argv[1])
    cache_path = Path(sys.argv[2])
    output_path = Path(sys.argv[3])

    config = json.loads(config_path.read_text(encoding="utf-8"))
    users = discover_users(config.get("defaultUser", ""))
    sessions = discover_sessions(
        config.get("sessionDirs", []),
        config.get("defaultSession", ""),
    )
    cache = load_cache(cache_path)

    payload = {
        "config": {
            "background": config["background"],
            "panelFraction": config["panelFraction"],
            "showWelcome": bool(config.get("showWelcome", True)),
            "defaultSession": config.get("defaultSession", ""),
            "envVars": config.get("envVars", []),
            "cachePath": str(cache_path),
        },
        "users": users,
        "sessions": sessions,
        "cache": cache,
    }

    output_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = output_path.with_suffix(".tmp")
    tmp_path.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    os.replace(tmp_path, output_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
