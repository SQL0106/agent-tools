#!/usr/bin/env python3
"""sdcard MCP server — 经宿主 Android 的 rsh 侧 sdcard CLI 操作 /sdcard。

纯 Python 标准库，无第三方依赖；MCP over stdio（每行一个 JSON-RPC 2.0
报文，无内嵌换行）。stdout 只输出协议报文，诊断信息一律走 stderr。

实现不重复任何 rsh / content call 逻辑，全部落到 ~/.local/bin 的三个 CLI：
  sdcard-scan   触发 MediaProvider 扫描（连调两次 scan_file）
  sdcard-put    写文件后自动扫描
  sdcard-rm     删除 /sdcard 下文件/目录（越界路径拒绝）

Tools:
  sdcard_info   挂载/容量/是否带 gid 1023 概览
  sdcard_scan   扫指定路径，或扫最近 N 分钟改动的文件
  sdcard_put    本地文件或 stdin 内容写入 /sdcard 并扫描
  sdcard_rm     删除 /sdcard 下文件（可选递归）
"""

import json
import os
import shutil
import subprocess
import sys

PROTOCOL_DEFAULT = "2024-11-05"
LOCAL_BIN = os.path.expanduser("~/.local/bin")
# CLI 都不在时给足时间：scan 单文件两次 content call + 1s 间隔可能 10s+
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
    """跑一个 sdcard CLI，返回 (ok, 输出摘要)。输出同时写 stderr 便于排障。"""
    path = find_cli(name)
    if not path:
        return False, "找不到命令 %s（检查 ~/.local/bin 是否已安装）" % name
    env = dict(os.environ)
    env["PATH"] = LOCAL_BIN + os.pathsep + env.get("PATH", "/usr/bin:/bin")
    cmd = [path] + args
    log("exec %s" % " ".join(cmd))
    try:
        r = subprocess.run(cmd, input=stdin, capture_output=True,
                           timeout=timeout, env=env)
    except subprocess.TimeoutExpired:
        return False, "%s 超时（>%ss）: %s" % (name, timeout, " ".join(args))
    except OSError as e:
        return False, "%s 启动失败: %r" % (name, e)
    out = r.stdout.decode("utf-8", "replace").strip()
    err = r.stderr.decode("utf-8", "replace").strip()
    if r.returncode != 0:
        return False, "%s 退出码 %d%s" % (
            name, r.returncode, ("；stderr: " + err[:600]) if err else "")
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
        "yes — 当前进程可直接写 /sdcard" if has_media_rw()
        else "NO — CLI 会用 sg media_rw 自愈重入（sdcard-put/-rm 需要）"))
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
        return ok_all, "扫描 %d 项:\n%s" % (len(paths), "\n".join(rows))
    if recent is None:
        recent = 15
    try:
        recent = int(recent)
        if recent < 1 or recent > 100000:
            raise ValueError
    except (TypeError, ValueError):
        return False, "recent_minutes 必须是正整数，收到 %r" % (a.get("recent_minutes"),)
    ok, msg = run_cli("sdcard-scan", ["-r", str(recent)], timeout=TIMEOUT_SCAN)
    return ok, "扫描最近 %d 分钟改动的文件:\n%s" % (recent, msg)


def tool_put(a):
    src, dst = a.get("src"), a.get("dst")
    content = a.get("content")
    if not src or not dst:
        return False, "需要 src 与 dst 参数"
    if not in_sdcard(dst):
        return False, "目标必须在 /sdcard 或 /storage/emulated/0 下: %s" % dst
    if src == "-":
        if content is None:
            return False, "src='-' 时必须给 content（作为 stdin 内容）"
        data = content.encode("utf-8")
    else:
        if not os.path.exists(src):
            return False, "源不存在: %s" % src
        data = None
    ok, msg = run_cli("sdcard-put", [src, dst], stdin=data, timeout=TIMEOUT_PUT)
    if not ok:
        return False, "sdcard-put 失败: %s" % msg
    # 落地路径（src 为文件且 dst 以 / 结尾时实际文件名会变）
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
    return True, "已写入 %s（%s 字节，媒体库已扫描）\n%s" % (landed, size, msg)


def tool_rm(a):
    paths = a.get("paths") or []
    if not paths:
        return False, "需要 paths（字符串数组）"
    bad = [p for p in paths if not in_sdcard(p)]
    if bad:
        return False, "拒绝删除 /sdcard 之外的路径: %s" % ", ".join(bad)
    args = (["-r"] if a.get("recursive") else []) + list(paths)
    ok, msg = run_cli("sdcard-rm", args, timeout=TIMEOUT_RM)
    if not ok:
        return False, "sdcard-rm 失败: %s" % msg
    return True, "删除结果:\n%s\n注意: 媒体库记录不会自动移除，可能残留指向空文件的幽灵条目。" % msg


TOOLS = [
    {"name": "sdcard_info",
     "description": "查看 /sdcard（宿主 /data/media/0）的挂载类型、剩余空间，以及当前进程是否带 gid 1023(media_rw)，"
                    "用来判断容器内能否直接读写 sdcard、为什么写入后媒体库看不到",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "sdcard_scan",
     "description": "触发宿主 MediaProvider 扫描，让媒体库感知容器内写入 /sdcard 的文件（相册/音乐 App 看不到时用）。"
                    "有 paths 就逐个扫；否则扫最近 recent_minutes 分钟内改动的文件",
     "inputSchema": {"type": "object", "properties": {
         "paths": {"type": "array", "items": {"type": "string"},
                   "description": "要扫描的绝对路径，如 /sdcard/Download/a.txt"},
         "recent_minutes": {"type": "integer",
                            "description": "无 paths 时扫最近 N 分钟，默认 15"}}}},
    {"name": "sdcard_put",
     "description": "把容器内文件或直接给的文本内容写入 /sdcard 并自动触发媒体库扫描（写入类操作走这个，不要用 shell 直接 cp）",
     "inputSchema": {"type": "object", "properties": {
         "src": {"type": "string", "description": "本地文件路径；'-' 表示用 content 作为 stdin 内容"},
         "dst": {"type": "string", "description": "目标，必须在 /sdcard 或 /storage/emulated/0 下"},
         "content": {"type": "string", "description": "src='-' 时的文本内容"}},
         "required": ["src", "dst"]}},
    {"name": "sdcard_rm",
     "description": "删除 /sdcard 下的文件或目录（recursive=true 时用 rm -r）。注意媒体库记录不会随之移除",
     "inputSchema": {"type": "object", "properties": {
         "paths": {"type": "array", "items": {"type": "string"},
                   "description": "要删除的绝对路径"},
         "recursive": {"type": "boolean", "description": "递归删除目录，默认 false"}},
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
