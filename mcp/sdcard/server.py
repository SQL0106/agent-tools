#!/usr/bin/env python3
"""sdcard MCP server — operate on /sdcard through the sdcard CLIs on the host, via rsh.

Pure Python standard library, no third-party dependencies; MCP over stdio (one JSON-RPC 2.0
message per line, no embedded newlines). stdout carries protocol messages only; all
diagnostics go to stderr.

No rsh / content call logic is duplicated here; everything delegates to the three CLIs in
~/.local/bin:
  sdcard-scan   trigger a MediaProvider scan (calls scan_file twice)
  sdcard-put    write a file and scan it
  sdcard-rm     delete files/directories under /sdcard (rejects out-of-scope paths)

Tools:
  sdcard_info   mount/capacity overview and whether gid 1023 is present
  sdcard_scan   scan given paths, or files modified in the last N minutes
  sdcard_put    write a local file or stdin content into /sdcard and scan it
  sdcard_rm     delete files under /sdcard (optionally recursive)
"""

import json
import os
import shutil
import subprocess
import sys

PROTOCOL_DEFAULT = "2024-11-05"
LOCAL_BIN = os.path.expanduser("~/.local/bin")
# Timeouts are generous when no CLI is present: scanning one file makes two content calls
# plus a 1s gap, which can exceed 10s.
TIMEOUT_INFO = 30
TIMEOUT_SCAN = 120
TIMEOUT_PUT = 600
TIMEOUT_RM = 180


def log(msg):
    sys.stderr.write("[sdcard] %s\n" % msg)
    sys.stderr.flush()


# --------------------------------------------------------------------------
# CLI discovery
# --------------------------------------------------------------------------

def find_cli(name):
    p = shutil.which(name)
    if p:
        return p
    p = os.path.join(LOCAL_BIN, name)
    return p if os.access(p, os.X_OK) else None


def run_cli(name, args, stdin=None, timeout=60):
    """Run one sdcard CLI, return (ok, output summary). Output also goes to stderr for debugging."""
    path = find_cli(name)
    if not path:
        return False, "command %s not found (is ~/.local/bin installed?)" % name
    env = dict(os.environ)
    env["PATH"] = LOCAL_BIN + os.pathsep + env.get("PATH", "/usr/bin:/bin")
    cmd = [path] + args
    log("exec %s" % " ".join(cmd))
    try:
        r = subprocess.run(cmd, input=stdin, capture_output=True,
                           timeout=timeout, env=env)
    except subprocess.TimeoutExpired:
        return False, "%s timed out (>%ss): %s" % (name, timeout, " ".join(args))
    except OSError as e:
        return False, "%s failed to start: %r" % (name, e)
    out = r.stdout.decode("utf-8", "replace").strip()
    err = r.stderr.decode("utf-8", "replace").strip()
    if r.returncode != 0:
        return False, "%s exited %d%s" % (
            name, r.returncode, ("; stderr: " + err[:600]) if err else "")
    return True, out or "(no output)"


# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------

def in_sdcard(p):
    return p == "/sdcard" or p.startswith("/sdcard/") or \
        p == "/storage/emulated/0" or p.startswith("/storage/emulated/0/")


def has_media_rw():
    try:
        return 1023 in os.getgroups()
    except OSError:
        return False


# --------------------------------------------------------------------------
# tools
# --------------------------------------------------------------------------

def tool_info(a):
    lines = []
    for title, cmd in (
            ("findmnt /sdcard", ["findmnt", "/sdcard"]),
            ("df -h /sdcard", ["df", "-h", "/sdcard"])):
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=TIMEOUT_INFO)
            body = (r.stdout or r.stderr).strip()
            lines.append("## %s\n%s" % (title, body or "(empty)"))
        except Exception as e:
            lines.append("## %s\nerror %r" % (title, e))
    lines.append("## gid 1023 (media_rw)\n%s" % (
        "yes — this process can write /sdcard directly" if has_media_rw()
        else "NO — the CLI re-executes itself via sg media_rw (needed by sdcard-put/-rm)"))
    clis = {n: find_cli(n) for n in ("sdcard-scan", "sdcard-put", "sdcard-rm")}
    lines.append("## CLI\n" + "\n".join(
        "%-12s %s" % (k, v or "MISSING") for k, v in clis.items()))
    return True, "\n\n".join(lines)


def tool_scan(a):
    paths = a.get("paths") or []
    recent = a.get("recent_minutes")
    if paths:
        rows, ok_all = [], True
        for p in paths:
            ok, msg = run_cli("sdcard-scan", [p], timeout=TIMEOUT_SCAN)
            ok_all = ok_all and ok
            rows.append("%s  %s  %s" % ("OK  " if ok else "FAIL", p, msg))
        return ok_all, "scanned %d path(s):\n%s" % (len(paths), "\n".join(rows))
    if recent is None:
        recent = 15
    try:
        recent = int(recent)
        if recent < 1 or recent > 100000:
            raise ValueError
    except (TypeError, ValueError):
        return False, "recent_minutes must be a positive integer, got %r" % (a.get("recent_minutes"),)
    ok, msg = run_cli("sdcard-scan", ["-r", str(recent)], timeout=TIMEOUT_SCAN)
    return ok, "scanned files modified in the last %d minutes:\n%s" % (recent, msg)


def tool_put(a):
    src, dst = a.get("src"), a.get("dst")
    content = a.get("content")
    if not src or not dst:
        return False, "src and dst are required"
    if not in_sdcard(dst):
        return False, "destination must be under /sdcard or /storage/emulated/0: %s" % dst
    if src == "-":
        if content is None:
            return False, "src='-' requires content (used as stdin)"
        data = content.encode("utf-8")
    else:
        if not os.path.exists(src):
            return False, "source not found: %s" % src
        data = None
    ok, msg = run_cli("sdcard-put", [src, dst], stdin=data, timeout=TIMEOUT_PUT)
    if not ok:
        return False, "sdcard-put failed: %s" % msg
    # Landed path (the actual file name changes when src is a file and dst ends with /)
    landed = dst
    try:
        if src != "-" and (os.path.isdir(dst) or dst.endswith("/")):
            landed = dst.rstrip("/") + "/" + os.path.basename(src)
    except OSError:
        pass
    size = "?"
    if landed.startswith("/sdcard/"):
        try:
            size = str(os.path.getsize(landed))
        except OSError:
            pass
    return True, "wrote %s (%s bytes, media scan done)\n%s" % (landed, size, msg)


def tool_rm(a):
    paths = a.get("paths") or []
    if not paths:
        return False, "paths is required (array of strings)"
    bad = [p for p in paths if not in_sdcard(p)]
    if bad:
        return False, "refusing to delete paths outside /sdcard: %s" % ", ".join(bad)
    args = (["-r"] if a.get("recursive") else []) + list(paths)
    ok, msg = run_cli("sdcard-rm", args, timeout=TIMEOUT_RM)
    if not ok:
        return False, "sdcard-rm failed: %s" % msg
    return True, "delete result:\n%s\nnote: media store records are not removed, ghost entries pointing at missing files may remain." % msg


TOOLS = [
    {"name": "sdcard_info",
     "description": "Show /sdcard (host /data/media/0) mount type and free space, and whether this process has gid 1023 (media_rw).",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "sdcard_scan",
     "description": "Trigger a host MediaProvider scan so the media store sees files written into /sdcard inside the container; scans each given path, or files modified in the last recent_minutes minutes.",
     "inputSchema": {"type": "object", "properties": {
         "paths": {"type": "array", "items": {"type": "string"},
                   "description": "absolute path to scan, e.g. /sdcard/Download/a.txt"},
         "recent_minutes": {"type": "integer",
                            "description": "scan files modified in the last N minutes when paths is absent, default 15"}}}},
    {"name": "sdcard_put",
     "description": "Write a local file or inline text into /sdcard and scan it into the media store (use this for writes instead of a plain shell cp).",
     "inputSchema": {"type": "object", "properties": {
         "src": {"type": "string", "description": "local file path; '-' means use content as stdin"},
         "dst": {"type": "string", "description": "destination, must be under /sdcard or /storage/emulated/0"},
         "content": {"type": "string", "description": "text content when src='-'"}},
         "required": ["src", "dst"]}},
    {"name": "sdcard_rm",
     "description": "Delete files or directories under /sdcard (recursive=true uses rm -r); media store records are not removed.",
     "inputSchema": {"type": "object", "properties": {
         "paths": {"type": "array", "items": {"type": "string"},
                   "description": "absolute path to delete"},
         "recursive": {"type": "boolean", "description": "delete directories recursively, default false"}},
         "required": ["paths"]}},
]

HANDLERS = {
    "sdcard_info": tool_info,
    "sdcard_scan": tool_scan,
    "sdcard_put": tool_put,
    "sdcard_rm": tool_rm,
}


# --------------------------------------------------------------------------
# MCP over stdio
# --------------------------------------------------------------------------

def send(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def handle(msg):
    if not isinstance(msg, dict):
        return
    method = msg.get("method")
    mid = msg.get("id")
    if mid is None:  # notification
        return
    if method == "initialize":
        pv = (msg.get("params") or {}).get("protocolVersion") or PROTOCOL_DEFAULT
        send({"jsonrpc": "2.0", "id": mid, "result": {
            "protocolVersion": pv,
            "capabilities": {"tools": {"listChanged": False}},
            "serverInfo": {"name": "sdcard", "version": "1.0.0"},
        }})
    elif method == "ping":
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
    elif method == "tools/list":
        send({"jsonrpc": "2.0", "id": mid, "result": {"tools": TOOLS}})
    elif method == "tools/call":
        p = msg.get("params") or {}
        name = p.get("name")
        fn = HANDLERS.get(name)
        if not fn:
            send({"jsonrpc": "2.0", "id": mid, "result": {
                "content": [{"type": "text", "text": "unknown tool: %s" % name}],
                "isError": True}})
            return
        try:
            ok, text = fn(p.get("arguments") or {})
        except Exception as e:
            ok, text = False, "tool %s raised: %r" % (name, e)
        send({"jsonrpc": "2.0", "id": mid, "result": {
            "content": [{"type": "text", "text": text}], "isError": (not ok)}})
    else:
        send({"jsonrpc": "2.0", "id": mid,
              "error": {"code": -32601, "message": "method not found: %s" % method}})


def main():
    log("up pid=%d media_rw=%s" % (os.getpid(), has_media_rw()))
    try:
        for raw in sys.stdin.buffer:
            line = raw.decode("utf-8", "replace").strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except Exception:
                log("bad json line: %r" % line[:200])
                continue
            try:
                handle(msg)
            except Exception as e:
                log("handler error: %r" % e)
    except KeyboardInterrupt:
        pass
    finally:
        log("down")


if __name__ == "__main__":
    main()
