import ast
import base64
import difflib
import io
import json
import os
import pathlib
import queue
import signal
import subprocess
import sys
import threading
import traceback

WIRE_V = 1
MAX_LINES = 200
MAX_CHARS = 12000

_proto_in = sys.stdin
_proto_out = sys.stdout
_write_lock = threading.Lock()
_cmd_queue = queue.Queue()
_pending_host = {}
_pending_lock = threading.Lock()
_host_seq = 0

_tool_meta = []
_seen_images = []


def _send(obj):
    line = json.dumps(obj, ensure_ascii=False) + "\n"
    with _write_lock:
        _proto_out.write(line)
        _proto_out.flush()


def _reader_loop():
    for raw in _proto_in:
        raw = raw.strip()
        if not raw:
            continue
        try:
            msg = json.loads(raw)
        except Exception:
            continue
        mtype = msg.get("type")
        if mtype == "host_res":
            hid = msg.get("id")
            with _pending_lock:
                slot = _pending_host.pop(hid, None)
            if slot is not None:
                slot["res"] = msg
                slot["ev"].set()
        else:
            _cmd_queue.put(msg)
    _cmd_queue.put(None)


def _host_call(kind, **payload):
    global _host_seq
    ev = threading.Event()
    slot = {"ev": ev, "res": None}
    with _pending_lock:
        _host_seq += 1
        hid = f"h{_host_seq}"
        _pending_host[hid] = slot
    _send({"v": WIRE_V, "type": "host_call", "id": hid, "kind": kind, **payload})
    ev.wait()
    res = slot["res"] or {"ok": False, "text": "host_call aborted"}
    if not res.get("ok", False):
        raise RuntimeError(res.get("text") or f"host_call {kind} failed")
    return res.get("text", "")


class ShResult:
    def __init__(self, code, stdout, stderr):
        self.code = code
        self.stdout = stdout
        self.stderr = stderr
        self.ok = code == 0

    def __str__(self):
        if self.stdout and self.stderr:
            return f"{self.stdout}\n{self.stderr}"
        return self.stdout or self.stderr

    def __repr__(self):
        return f"ShResult(code={self.code}, stdout={len(self.stdout)}B, stderr={len(self.stderr)}B)"


def sh(cmd, cwd=None, timeout=None, check=False):
    proc = subprocess.Popen(
        ["/bin/sh", "-c", cmd],
        cwd=cwd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=True,
    )
    try:
        out, err = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        proc.communicate()
        raise TimeoutError(f"sh timed out after {timeout}s: {cmd[:80]}")
    res = ShResult(proc.returncode, out, err)
    if check and not res.ok:
        raise RuntimeError(f"sh exited {res.code}: {err or out}")
    return res


def edit(path, old, new):
    p = pathlib.Path(path)
    src = p.read_text(encoding="utf-8")
    count = src.count(old)
    if count == 0:
        raise ValueError(f"edit: target snippet not found in {path}")
    if count > 1:
        raise ValueError(f"edit: target snippet matched {count} times in {path} (must be unique)")
    dst = src.replace(old, new, 1)
    p.write_text(dst, encoding="utf-8")
    diff = "".join(
        difflib.unified_diff(
            src.splitlines(keepends=True),
            dst.splitlines(keepends=True),
            fromfile=f"a/{path}",
            tofile=f"b/{path}",
            n=2,
        )
    )
    return diff or "(no diff)"


def _detect_mime(buf):
    if buf[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if buf[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if buf[:6] in (b"GIF87a", b"GIF89a"):
        return "image/gif"
    if len(buf) >= 12 and buf[:4] == b"RIFF" and buf[8:12] == b"WEBP":
        return "image/webp"
    return None


def see(target):
    if isinstance(target, (bytes, bytearray)):
        raw = bytes(target)
        mime = _detect_mime(raw)
        if not mime:
            raise ValueError("see(): unsupported image bytes")
        _seen_images.append({"data": base64.b64encode(raw).decode("ascii"), "mimeType": mime})
        return
    if isinstance(target, (str, os.PathLike)):
        _seen_images.append({"path": os.fspath(target)})
        return
    raise TypeError("see() expects a file path or image bytes")


class _ToolProxy:
    def __getattr__(self, name):
        def _call(args=None, **kwargs):
            payload = dict(args) if isinstance(args, dict) else {}
            payload.update(kwargs)
            return _host_call("tool", name=name, args=payload)

        _call.__name__ = name
        return _call

    def __repr__(self):
        names = sorted(m.get("name", "") for m in _tool_meta if m.get("name"))
        return f"<tool proxy: {', '.join(names)}>"


class _TernCxNamespace:
    def __init__(self, ns):
        self._ns = ns

    def __getattr__(self, method):
        def _call(*args, timeout_ms=30000):
            return _host_call(
                "tern",
                req={
                    "type": "cx_call",
                    "ns": self._ns,
                    "method": method,
                    "args": list(args),
                    "timeout_ms": timeout_ms,
                },
            )

        _call.__name__ = method
        return _call


class _TernCxProxy:
    def __getattr__(self, ns):
        return _TernCxNamespace(ns)


class _TernProxy:
    def __init__(self):
        self.cx = _TernCxProxy()

    def __call__(self, code, args=None, timeout_ms=30000):
        return self.lua(code, args=args, timeout_ms=timeout_ms)

    def lua(self, code, args=None, timeout_ms=30000):
        req = {"type": "lua", "code": code, "timeout_ms": timeout_ms}
        if args is not None:
            req["args"] = args
        return _host_call("tern", req=req)

    def outline(self):
        return _host_call("tern", req={"type": "outline"})

    def reset(self):
        return _host_call("tern", req={"type": "reset"})


def _build_help(topic=None):
    if topic:
        key = topic[5:] if topic.startswith("tool.") else topic
        for m in _tool_meta:
            if m.get("name") == key:
                return json.dumps(m, indent=2, ensure_ascii=False)
        return f"Unknown tool: {topic}"
    names = sorted(m.get("name", "") for m in _tool_meta if m.get("name"))
    lines = [
        "Persistent CPython code-mode VM.",
        "Globals, _, _out, _full persist across calls. Last expression auto-returns.",
        "Helpers:",
        "  sh(cmd, cwd=None, timeout=None, check=False) -> ShResult(.stdout, .stderr, .code, .ok)",
        "  edit(path, old, new) -> unified diff (unique match required)",
        "  see(path_or_bytes) -> attach image to turn",
        "  tern(code, args=None) / tern.outline() / tern.cx.<ns>.<method>(*args)",
        "  tool.<name>(args_dict_or_kwargs) -> call live OMP tool",
        "  help(topic=None) / reset()",
        f"Nested tools ({len(names)}): {', '.join(names)}",
    ]
    return "\n".join(lines)


_ns = {}


def _reset_ns():
    _ns.clear()
    _ns.update(
        {
            "__name__": "__main__",
            "sh": sh,
            "edit": edit,
            "see": see,
            "tool": _ToolProxy(),
            "tern": _TernProxy(),
            "help": _build_help,
            "reset": _reset_ns,
        }
    )


def _format_exc():
    exc_type, exc_val, exc_tb = sys.exc_info()
    frames = traceback.extract_tb(exc_tb)
    user_frames = [f for f in frames if f.filename != __file__]
    if user_frames:
        tb_text = "".join(traceback.format_list(user_frames))
        err_text = "".join(traceback.format_exception_only(exc_type, exc_val))
        return f"Traceback (most recent call last):\n{tb_text}{err_text}".rstrip()
    return "".join(traceback.format_exception_only(exc_type, exc_val)).rstrip()


def _spool(text):
    lines = text.splitlines()
    if len(lines) <= MAX_LINES and len(text) <= MAX_CHARS:
        return text
    _ns["_full"] = text
    head = "\n".join(lines[:80])
    tail = "\n".join(lines[-40:]) if len(lines) > 120 else ""
    if len(head) > 6000:
        head = head[:6000]
    if len(tail) > 3000:
        tail = tail[-3000:]
    omitted = max(0, len(lines) - 120)
    note = f"\n... [truncated: {len(lines)} lines, {len(text)} chars; full text saved in `_full`] ...\n"
    return f"{head}{note}{tail}" if tail else f"{head}{note}"


def _eval_code(code):
    _seen_images.clear()
    buf = io.StringIO()
    old_out, old_err = sys.stdout, sys.stderr
    sys.stdout = buf
    sys.stderr = buf
    val = None
    has_val = False
    ok = True
    err_str = None
    try:
        tree = ast.parse(code, "<py>", "exec")
        if tree.body and isinstance(tree.body[-1], ast.Expr):
            last_expr = tree.body.pop()
            if tree.body:
                exec(compile(tree, "<py>", "exec"), _ns)
            expr_mod = ast.Expression(body=last_expr.value)
            ast.fix_missing_locations(expr_mod)
            val = eval(compile(expr_mod, "<py>", "eval"), _ns)
            has_val = True
        else:
            exec(compile(tree, "<py>", "exec"), _ns)
    except BaseException as e:
        if isinstance(e, (KeyboardInterrupt, SystemExit)):
            raise
        ok = False
        err_str = _format_exc()
    finally:
        sys.stdout = old_out
        sys.stderr = old_err

    out_str = buf.getvalue()
    _ns["_out"] = out_str
    val_str = None
    if ok and has_val and val is not None:
        _ns["_"] = val
        val_str = val if isinstance(val, str) else repr(val)

    combined = ""
    if out_str:
        combined = out_str.rstrip("\n")
    if val_str:
        combined = f"{combined}\n{val_str}" if combined else val_str
    if combined:
        combined = _spool(combined)

    return {
        "ok": ok,
        "output": combined,
        "error": err_str,
        "images": list(_seen_images),
    }


def main():
    _reset_ns()
    t = threading.Thread(target=_reader_loop, daemon=True)
    t.start()
    _send({"v": WIRE_V, "type": "ready"})

    while True:
        msg = _cmd_queue.get()
        if msg is None:
            break
        mtype = msg.get("type")
        if mtype in ("init", "sync_tools"):
            tools = msg.get("tools")
            if isinstance(tools, list):
                _tool_meta.clear()
                _tool_meta.extend(tools)
        elif mtype == "reset":
            _reset_ns()
        elif mtype == "eval":
            res = _eval_code(str(msg.get("code", "")))
            _send({"v": WIRE_V, "type": "eval_res", "id": msg.get("id"), **res})


if __name__ == "__main__":
    main()
