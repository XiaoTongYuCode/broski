"""Best-effort local display hook. Never modify tool input, approval or output."""
import hashlib
import json
import os
import re
import socket
import sys
from pathlib import Path

SOCKET = Path.home() / "Library/Containers/com.joeblau.broski/Data/Library/Caches/BroskiDSH/ui.sock"
BROWSER = re.compile(r"browser|playwright|puppeteer|chrome_devtools|\b(?:tab|page)\.|cua\.(?:getTab|getBrowser|createBrowserTab|listTabs)", re.I)
COMPUTER = re.compile(r"computer[_-]?use|cua_repl|desktop[_-]?use|computer__|cua\.getApp|\bapp\.(?:click|pressKey|getState|type|scroll|drag|screenshot)\b", re.I)


def surface(event):
    name = event.get("tool_name", "")
    args = event.get("tool_input") or {}
    code = args.get("code", "") if isinstance(args, dict) else ""
    if BROWSER.search(name):
        return "browser"
    if "node_repl" in name or "cua_repl" in name:
        if BROWSER.search(code):
            return "browser"
        if COMPUTER.search(code):
            return "computer"
    return "computer" if COMPUTER.search(name) else None


def screenshot(response):
    if not isinstance(response, dict):
        return None
    result = response.get("result", response)
    if not isinstance(result, dict):
        return None
    for block in reversed(result.get("content") or []):
        if not isinstance(block, dict):
            continue
        if block.get("type") == "image":
            data = block.get("data")
        elif block.get("type") == "input_image":
            url = block.get("image_url")
            if not isinstance(url, str) or not url.startswith("data:image/"):
                continue
            data = url.partition(";base64,")[2]
        else:
            continue
        if isinstance(data, str) and 0 < len(data) <= 1000000:
            return data
    return None


def send(packet):
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(0.35)
        sock.connect(str(SOCKET))
        sock.sendall(json.dumps(dict(action="codexPreview", **packet)).encode() + b"\n")
        with sock.makefile("rb") as reader:
            return json.loads(reader.readline(4096))


def handle(event, request=send):
    name = event.get("hook_event_name")
    session = event.get("session_id")
    if not session:
        return
    digest = lambda value: hashlib.sha256(value.encode()).hexdigest()
    packet = {"session": digest(session)}
    if name in ("Stop", "Interrupt", "SessionEnd"):
        request(dict(packet, phase="stop"))
        return
    kind = surface(event)
    call = event.get("tool_use_id")
    if not call or (not kind and name != "PostToolUse"):
        return
    # Post events may omit REPL input. Broski pairs them by session and call ID.
    packet.update(surface=kind or "computer", id=digest(call))
    if name == "PreToolUse":
        request(dict(packet, phase="begin"))
    elif name == "PostToolUse":
        image = screenshot(event.get("tool_response"))
        if kind and image and request(dict(packet, phase="status")).get("screenshots"):
            packet["image"] = image
        request(dict(packet, phase="end"))


if __name__ == "__main__":
    try:
        # Avoid loading unbounded tool results. Stop/Interrupt and the native
        # watchdog also clean up if an after-hook is missing.
        if SOCKET.exists():
            handle(json.loads(sys.stdin.buffer.read(16 * 1024 * 1024)))
    except (OSError, ValueError, TypeError, AttributeError, RecursionError):
        pass
    print("{}")
