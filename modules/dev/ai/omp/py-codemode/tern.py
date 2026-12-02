if "tern" not in globals():
    import json as _tern_json, os as _tern_os, re as _tern_re, socket as _tern_socket

    def _tern_compute_sock():
        run = _tern_os.environ.get("TERN_LUA_RUNTIME_DIR") or _tern_os.path.join(
            _tern_os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "tern-lua"
        )
        key = (_tern_os.environ.get("TERN_WINDOW_KEY") or "main").strip()
        safe = _tern_re.fullmatch(r"[A-Za-z0-9._-]+", key) and not key.startswith(".") and ".." not in key
        return _tern_os.path.join(run, "win-%s.sock" % (key[:48] if safe else "main"))

    _TERN_SOCK = globals().get("_TERN_SOCK") or _tern_compute_sock()
    _TERN_MIMES = ((b"\x89PNG\r\n\x1a\n", "image/png"), (b"\xff\xd8\xff", "image/jpeg"), (b"GIF87a", "image/gif"), (b"GIF89a", "image/gif"))

    def _tern_emit(path):
        try:
            with open(_tern_os.path.expanduser(path), "rb") as handle:
                raw = handle.read()
        except OSError:
            return
        mime = next((m for magic, m in _TERN_MIMES if raw.startswith(magic)), None)
        if mime is None and raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
            mime = "image/webp"
        emit = globals().get("__omp_emit_image")
        if mime and emit:
            emit({"mimeType": mime, "data": raw})

    def _tern_call(req, timeout_ms=30000):
        if not _tern_os.path.exists(_TERN_SOCK):
            raise RuntimeError("Tern window bridge socket not found (not running inside Tern with tern-lua plugin).")
        body = dict(req)
        body.update({"v": 1, "session_id": "omp-%d" % _tern_os.getpid()})
        body.setdefault("timeout_ms", timeout_ms)
        sock = _tern_socket.socket(_tern_socket.AF_UNIX, _tern_socket.SOCK_STREAM)
        sock.settimeout(max(5.0, timeout_ms / 1000 + 5))
        buf = b""
        try:
            sock.connect(_TERN_SOCK)
            sock.sendall((_tern_json.dumps(body) + "\n").encode("utf-8"))
            while b"\n" not in buf:
                chunk = sock.recv(65536)
                if not chunk:
                    break
                buf += chunk
        finally:
            sock.close()
        line = buf.split(b"\n", 1)[0].strip()
        if not line:
            raise RuntimeError("Tern bridge closed without a reply")
        res = _tern_json.loads(line.decode("utf-8", "replace"))
        for image in res.get("images") or []:
            _tern_emit(image)
        if res.get("ok") is False:
            raise RuntimeError(str(res.get("text") or "tern call failed"))
        return str(res.get("text") or "")

    class _TernNs:
        def __init__(self, ns):
            self._ns = ns

        def __getattr__(self, method):
            def call(*args, timeout_ms=30000):
                return _tern_call(
                    {"type": "cx_call", "ns": self._ns, "method": method, "args": list(args)}, timeout_ms
                )

            return call

    class _TernCx:
        def __getattr__(self, ns):
            return _TernNs(ns)

    class _Tern:
        cx = _TernCx()

        def __call__(self, code, args=None, timeout_ms=30000):
            req = {"type": "lua", "code": code, "timeout_ms": timeout_ms}
            if args is not None:
                req["args"] = args
            return _tern_call(req, timeout_ms)

        lua = __call__

        def outline(self):
            return _tern_call({"type": "outline"})

        def reset(self):
            return _tern_call({"type": "reset"})

        def __repr__(self):
            return "<tern bridge %s>" % _TERN_SOCK

    tern = _Tern()
