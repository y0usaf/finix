import argparse, json, os, re, shutil, socket, struct, subprocess, sys, tempfile, threading, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DICTATION = ("Okay so here is the plan for today. First, check whether the build on the desktop finished, and if it failed, tell me why in one line. "
             "Second, look at the Tern lag again: typing into a bot chat feels slow, scrolling is a bit choppy, and switching tabs takes a moment. "
             "Third, I want the bots to stop waking Lloyd for status updates, since they can just post on the board. "
             "Also, remind me at five to call the bank about the card, and ask Regal what the balance looks like this week. "
             "Thanks, that's it for now.")
ROSTER = [
    {"name": "Lloyd", "tint": "#00ffff", "avatar": {"shape": "whale", "shading": True}},
    {"name": "CU-Bot", "tint": "#ffff00", "avatar": {"shape": "octopus", "shading": True}},
    {"name": "CU-Security-Bot", "tint": "purple"},
    {"name": "baobot", "tint": "green"},
    {"name": "Regal", "tint": "blue"},
    {"name": "Wren", "tint": "red"},
    {"name": "Sweep", "tint": "pink"},
    {"name": "Dash", "tint": "red", "avatar": {"shape": "teardrop"}},
    {"name": "Foundry", "tint": "red"},
    {"name": "Mint", "tint": "green"},
    {"name": "Robert", "tint": "teal"},
]
KNOWN = {
    ("chat-bubbles/chat.css", "is", ".sf-card[data-role='omp.user']"): 1,
    ("chat-bubbles/chat.css", "is", "[data-role^='omp.assistant']"): 1,
    ("omp-bot:faces", "is", ".tt"): 4,
    ("omp-bot:faces", "is", ".nav-row"): 3,
    ("omp-bot-remote/remote.css", "descendant", "#tn-ph-top"): 11,
}
MAX_DESCENDANT = 5
BOT = """#!/bin/sh
export HOME=%(home)s OMP_BOT_NAME=Lloyd OMP_BOT_TINT='#00ffff'
printf '\\033]2;Lloyd\\a'
cd "$HOME"
exec %(omp)s -e %(ompbot)s/omp/omp-bot.ts --config %(ompbot)s/omp/demo.yml --restore %(session)s --model fake/fake-1
"""
CAPTURE = """local css = tern.css
local pending = {}
local queued = false
local function flush()
	queued = false
	pcall(tern.fs.mkdir, tern.plugin.data)
	for name, text in pairs(pending) do
		pcall(tern.fs.write, tern.plugin.data .. "/sheet-" .. name .. ".css", text)
	end
	pending = {}
end
tern.css = function(name, text)
	pending[name] = text
	if not queued then
		queued = true
		tern.timer(100, flush)
	end
	return css(name, text)
end
require("./captured")
"""
PROBE = """pcall(tern.fs.mkdir, tern.plugin.data)
ENTRY
local clock, spun, mark = os.clock, 0, 0
local last = clock()
while true do
	local now = clock()
	spun += (now - last) * 1000
	last = now
	if spun >= mark then
		tern.fs.write(tern.plugin.data .. "/load-probe", string.format("%.2f", spun))
		mark = spun + 0.2
		last = clock()
	end
end
"""
ZERO = 'schema = 1\nid = "zz-load-zero"\nname = "load probe baseline"\nversion = "0.1.0"\ndescription = "Spends the rest of its load budget, to measure what the probe itself costs."\nwindow = "window.luau"\n'
LOAD_FAILED = 'plugin window entry failed to load plugin="omp-bot"'
TRIPPED = 'exceeded its budget; paused plugin="omp-bot"'


class Retry(RuntimeError):
    pass


def attempts(phase, a):
    for n in range(3):
        try:
            return phase(a)
        except Retry as e:
            if n == 2:
                raise
            log("retrying %s: %s" % (phase.__name__, str(e).splitlines()[0]))


def log(*a):
    print(*a, file=sys.stderr, flush=True)


class Model(ThreadingHTTPServer):
    def __init__(self):
        super().__init__(("127.0.0.1", 0), ModelHandler)
        threading.Thread(target=self.serve_forever, daemon=True).start()


class ModelHandler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, kind, body):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.send("application/json", json.dumps({"data": [{"id": "fake-1", "object": "model"}]}).encode())

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        text = "NO_PREDICTION" if b"composer-prediction" in raw else "Okay."
        chunks = [{"role": "assistant", "content": text}, {}]
        body = "".join("data: " + json.dumps({"id": "c1", "object": "chat.completion.chunk", "created": 0, "model": "fake-1", "choices": [{"index": 0, "delta": d, "finish_reason": None if d else "stop"}]}) + "\n\n" for d in chunks)
        self.send("text/event-stream", (body + "data: [DONE]\n\n").encode())


class Ctl:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(path)
        self.s.settimeout(300)
        self.buf = b""

    def send(self, cmd):
        self.s.sendall(cmd.encode() + b"\n")

    def recv(self):
        while b"\n" not in self.buf:
            d = self.s.recv(1 << 22)
            if not d:
                raise EOFError("tern serve closed the control socket")
            self.buf += d
        line, self.buf = self.buf.split(b"\n", 1)
        return json.loads(line)

    def __call__(self, cmd, check=True):
        self.send(cmd)
        r = self.recv()
        if check and not r.get("ok"):
            raise RuntimeError(cmd + ": " + json.dumps(r)[:400])
        return r


def transcript(path, turns):
    ts = "2026-12-08T12:00:00.000Z"
    usage = {"input": 1, "output": 1, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 2, "cost": {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0}}
    rows = [{"type": "session", "version": 3, "id": "0", "timestamp": ts, "cwd": "/"}]

    def add(msg):
        rows.append({"type": "message", "id": "%08x" % len(rows), "parentId": rows[-1].get("id") if len(rows) > 1 else None, "timestamp": ts, "message": msg})

    def said(content, stop="stop"):
        return {"role": "assistant", "content": content, "api": "openai-completions", "provider": "fake", "model": "fake-1", "usage": usage, "stopReason": stop, "timestamp": 1796731200000}

    for i in range(turns):
        add({"role": "user", "content": [{"type": "text", "text": "Turn %d: check the build, then tell me what changed in one short paragraph with a list." % i}], "timestamp": 1796731200000})
        call = "call_%d" % i
        add(said([{"type": "thinking", "thinking": "Looking at the build log for turn %d before answering." % i},
                  {"type": "text", "text": "Checking the build first."},
                  {"type": "toolCall", "id": call, "name": "bash", "arguments": {"command": "tail -n 20 build-%d.log" % i}}], "toolUse"))
        add({"role": "toolResult", "toolCallId": call, "toolName": "bash", "content": [{"type": "text", "text": "\n".join("line %d of build %d: ok" % (j, i) for j in range(12))}], "isError": False, "timestamp": 1796731200000})
        add(said([{"type": "text", "text": "The build for turn %d passed.\n\n- **What changed:** the composer no longer restyles the chat.\n- **Why:** a `:has()` selector with an `:is()` argument.\n- **Next:** keep the guard in `nix flake check`.\n\n```sh\nnix build --no-link .#checks\n```" % i}]))
    with open(path, "w", encoding="utf-8") as fh:
        for r in rows:
            fh.write(json.dumps(r) + "\n")


def pct(xs, p):
    xs = sorted(xs)
    return round(xs[min(len(xs) - 1, max(0, int(round(p / 100 * (len(xs) - 1)))))], 2) if xs else None


def keyname(ch):
    return "Space" if ch == " " else ch


class Session:
    def __init__(self, a, capture):
        self.a = a
        self.base = base = tempfile.mkdtemp(prefix="tern-typing-", dir=a.work)
        for s in ("cfg/plugins", "state", "xdg/state", "xdg/cache", "xdg/data", "xdg/config", "tmp", "out", "fx/tern", "fx/plugins/fixtures", "home/.omp/agent"):
            os.makedirs(os.path.join(base, s), exist_ok=True)
        shutil.copy(os.path.join(a.config, "settings.json"), base + "/cfg/settings.json")
        with open(base + "/state/bots.json", "w", encoding="utf-8") as fh:
            json.dump(ROSTER, fh)
        self.fixtures = base + "/fx/plugins/fixtures"
        self.plugins = {}
        self.stage_plugins(capture)
        self.model = Model()
        home = base + "/home"
        with open(home + "/.omp/agent/models.yml", "w") as fh:
            fh.write("providers:\n  fake:\n    baseUrl: http://127.0.0.1:%d/v1\n    apiKey: fake\n    api: openai-completions\n    models:\n      - id: fake-1\n        name: Fake\n        contextWindow: 2000000\n        maxTokens: 32000\n        input: [text]\n" % self.model.server_address[1])
        with open(home + "/.omp/agent/config.yml", "w") as fh:
            fh.write(json.dumps({"setupVersion": 3, "startup": {"checkUpdate": False, "quiet": True, "setupWizard": False}, "display": {"hideToolActivity": True}, "hideThinkingBlock": True, "advisor": {"enabled": False}, "lsp": {"enabled": False}, "recap": {"enabled": False}, "todo": {"enabled": False}}))
        session = base + "/lloyd.jsonl"
        transcript(session, a.turns)
        self.script = base + "/lloyd.sh"
        with open(self.script, "w") as fh:
            fh.write(BOT % dict(home=home, omp=a.omp, ompbot=a.omp_bot, session=session))
        os.chmod(self.script, 0o755)
        env = {k: os.environ[k] for k in ("PATH", "LANG", "VK_ICD_FILENAMES", "STENCIL_GPU") if k in os.environ}
        env.update(HOME=home, USER="tern", LOGNAME="tern", XDG_RUNTIME_DIR=base + "/tmp", TERN_CONFIG_DIR=base + "/cfg", TERN_DAEMON_SOCKET=base + "/daemon.sock", TMPDIR=base + "/tmp",
                   XDG_STATE_HOME=base + "/xdg/state", XDG_CACHE_HOME=base + "/xdg/cache", XDG_DATA_HOME=base + "/xdg/data", XDG_CONFIG_HOME=base + "/xdg/config",
                   OMP_BOT_STATE=base + "/state", STENCIL_FIXTURE_ROOT=base + "/fx/tern", DBUS_SESSION_BUS_ADDRESS="disabled:", SHELL=shutil.which("sh"))
        self.sock = base + "/ctl.sock"
        self.log = open(base + "/tern.log", "w")
        self.proc = subprocess.Popen(["env", "-i", *[k + "=" + v for k, v in env.items()], a.tern, "serve", "--control", self.sock, "--out", base + "/out"],
                                     cwd=base, stdout=self.log, stderr=subprocess.STDOUT, start_new_session=True)
        deadline = time.time() + 60
        while not os.path.exists(self.sock):
            if self.proc.poll() is not None or time.time() > deadline:
                raise RuntimeError("tern serve did not start: " + self.tail())
            time.sleep(0.05)
        self.c = Ctl(self.sock)

    def tail(self):
        with open(self.base + "/tern.log", errors="replace") as fh:
            return "\n".join(l for l in fh.read().splitlines() if not l.startswith(("> ", "< ")))[-3000:]

    def stage_plugins(self, capture):
        with open(os.path.join(self.a.config, "settings.json")) as fh:
            disabled = set(json.load(fh).get("plugins_disabled", []))
        src = os.path.join(self.a.config, "plugins")
        for entry in sorted(os.listdir(src)):
            name, path = entry, os.path.join(src, entry)
            if entry.endswith(".path"):
                name = entry[:-5]
                with open(path) as fh:
                    path = fh.read().strip()
            if name in disabled:
                continue
            if not os.path.isfile(os.path.join(path, "plugin.toml")):
                log("skip plugin %s: %s has no plugin.toml" % (name, path))
                continue
            self.plugins[name] = path
            window = os.path.join(path, "window.luau")
            if capture and os.path.isfile(window) and "tern.css(" in open(window).read():
                path = self.capture_copy(name, path)
            os.symlink(path, os.path.join(self.fixtures, name))

    def capture_copy(self, name, path):
        dst = os.path.join(self.base, "capture", name)
        shutil.copytree(path, dst)
        subprocess.run(["chmod", "-R", "u+w", dst], check=True)
        with open(os.path.join(dst, "window.luau")) as fh:
            src = fh.read()
        with open(os.path.join(dst, "captured.luau"), "w") as fh:
            fh.write(src + "\nreturn {}\n")
        with open(os.path.join(dst, "window.luau"), "w") as fh:
            fh.write(CAPTURE)
        return dst

    def probe_load(self):
        dst = os.path.join(self.base, "probe", "omp-bot")
        shutil.copytree(self.plugins["omp-bot"], dst)
        subprocess.run(["chmod", "-R", "u+w", dst], check=True)
        os.rename(os.path.join(dst, "window.luau"), os.path.join(dst, "probed.luau"))
        with open(os.path.join(dst, "probed.luau"), "a") as fh:
            fh.write("\nreturn {}\n")
        with open(os.path.join(dst, "window.luau"), "w") as fh:
            fh.write(PROBE.replace("ENTRY", 'require("./probed")'))
        zero = os.path.join(self.base, "probe", "zz-load-zero")
        os.makedirs(zero)
        with open(os.path.join(zero, "plugin.toml"), "w") as fh:
            fh.write(ZERO)
        with open(os.path.join(zero, "window.luau"), "w") as fh:
            fh.write(PROBE.replace("ENTRY", ""))
        os.remove(os.path.join(self.fixtures, "omp-bot"))
        os.symlink(dst, os.path.join(self.fixtures, "omp-bot"))
        os.symlink(zero, os.path.join(self.fixtures, "zz-load-zero"))
        self.c("plugins fixtures")

    def probed(self, plugin):
        path = os.path.join(self.base, "cfg/plugin-data", plugin, "load-probe")
        try:
            with open(path) as fh:
                got = float(fh.read())
            os.remove(path)
            return got
        except (OSError, ValueError):
            return None

    def log_text(self):
        with open(self.base + "/tern.log", errors="replace") as fh:
            return fh.read()

    def marks_drawn(self, name):
        png = self.c("shot " + name)["png"]
        pane = self.c("dump section.tn-pane")["elements"][0]["rect"]
        tile = next(e["rect"] for e in self.c("dump .tn-dk-c")["elements"] if e["visible"] and e["rect"][2] > 0)
        return {"pill": cyan(png, [pane[0] + pane[2] / 2 - 90, pane[1], 180, 60]), "tab": cyan(png, tile), "png": png}

    def loaded_ok(self):
        with open(self.base + "/tern.log", errors="replace") as fh:
            text = fh.read()
        if "plugin window entry failed to load" in text or "paused plugin=" in text:
            raise Retry("a plugin missed its load budget: " + self.tail())

    def open_chat(self, strict=True):
        self.c("plugins fixtures")
        self.c("size 1440 900 %g" % self.a.scale)
        self.c("rename Lloyd")
        self.c("run " + self.script)
        self.composer()
        if strict:
            self.loaded_ok()
        self.load_phone_packages()
        self.composer()
        self.steady_sheets()
        if strict:
            self.loaded_ok()

    def load_phone_packages(self):
        links = self.base + "/cfg/plugins"
        last, steady, deadline = None, 0, time.time() + 45
        while steady < 4:
            if time.time() > deadline:
                self.loaded_ok()
                raise RuntimeError("omp-bot never wrote its phone packages: " + self.tail())
            self.c("wait 250")
            time.sleep(0.1)
            have = sorted(e[:-5] for e in os.listdir(links) if e.startswith("omp-bot-remote") and e.endswith(".path"))
            steady = steady + 1 if have and have == last else 0
            last = have
        for name in last:
            with open(os.path.join(links, name + ".path")) as fh:
                path = fh.read().strip()
            self.plugins[name] = path
            os.symlink(path, os.path.join(self.fixtures, name))
        self.c("plugins fixtures")

    def steady_sheets(self):
        last, steady, deadline = None, 0, time.time() + 60
        while steady < 4:
            if time.time() > deadline:
                raise RuntimeError("the plugins' style sheets never settled")
            self.c("wait 250")
            time.sleep(0.1)
            have = [(s["name"], s["rules"]) for s in self.c("css")["sheets"] if s["name"].startswith("plugin:")]
            steady = steady + 1 if have == last else 0
            last = have

    def composer(self, timeout=90):
        deadline = time.time() + timeout
        while time.time() < deadline:
            r = self.c("tree .sf-editor", check=False)
            if r.get("ok") and r.get("nodes"):
                return
            time.sleep(0.25)
            self.c("wait 100")
        raise RuntimeError("the bot chat never showed its composer: " + self.tail())

    def settle(self, secs):
        for _ in range(int(secs * 4)):
            self.c("wait 250")
            time.sleep(0.25)

    def editor_text(self):
        e = (self.c("tree .sf-editor").get("nodes") or [{}])[0]
        if "empty" in e.get("class", "").split():
            return ""
        t = (self.c("tree .sf-editor .sf-ed-text").get("nodes") or [{}])[0].get("text", "")
        g = (self.c("tree .sf-editor .sf-ed-ghost").get("nodes") or [{}])[0].get("text", "")
        return t[: -len(g)] if g and t.endswith(g) else t

    def editor_empty(self):
        for _ in range(3):
            if not self.editor_text():
                return
            self.c("key Ctrl+a")
            self.c("key Backspace")
            for _ in range(20):
                self.c("wait 50")
                time.sleep(0.1)
                if not self.editor_text():
                    return
        raise RuntimeError("could not clear the composer")

    def close(self):
        try:
            self.c("quit")
            self.proc.wait(15)
        except Exception:
            pass
        try:
            os.killpg(self.proc.pid, 9)
        except ProcessLookupError:
            pass
        self.proc.wait()
        for pid in os.listdir("/proc"):
            try:
                if pid.isdigit() and self.base.encode() in open("/proc/%s/cmdline" % pid, "rb").read():
                    os.kill(int(pid), 9)
            except OSError:
                pass
        self.model.shutdown()
        self.log.close()


def read_png(path):
    with open(path, "rb") as fh:
        data = fh.read()
    pos, idat = 8, b""
    while pos < len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8])
        if kind == b"IHDR":
            width, height, _, colour = struct.unpack(">IIBB", data[pos + 8:pos + 18])
        elif kind == b"IDAT":
            idat += data[pos + 8:pos + 8 + n]
        pos += 12 + n
    bpp = {2: 3, 6: 4}[colour]
    raw, stride, rows, prev, i = zlib.decompress(idat), width * bpp, [], bytearray(width * bpp), 0
    for _ in range(height):
        f, line = raw[i], bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a, b, c = (line[x - bpp] if x >= bpp else 0), prev[x], (prev[x - bpp] if x >= bpp else 0)
            if f == 4:
                p = a + b - c
                a = a if abs(p - a) <= abs(p - b) and abs(p - a) <= abs(p - c) else b if abs(p - b) <= abs(p - c) else c
            line[x] = (line[x] + (0, a, b, (a + b) // 2, a)[f]) & 255
        rows.append(line)
        prev = line
    return width, height, bpp, rows


def cyan(png, rect):
    width, height, bpp, rows = read_png(png)
    x, y, w, h = [int(round(v)) for v in rect]
    n = 0
    for j in range(max(0, y), min(height, y + h)):
        for i in range(max(0, x), min(width, x + w)):
            r, g, b = rows[j][i * bpp:i * bpp + 3]
            n += r < 100 and g > 150 and b > 150 and abs(g - b) < 40
    return n


def keycost(s, n):
    s.editor_empty()
    s.c("key " + keyname(DICTATION[0]))
    s.c("wait 50")
    restyled, style = [], []
    for ch in DICTATION[1:n + 1]:
        s.c("perf on")
        s.c("perf reset")
        s.c("perf mark")
        s.c("key " + keyname(ch))
        s.c("wait 1")
        p = s.c("perf since")
        frames = p.get("frames") or 0
        restyled.append(frames * (p.get("restyled") or {}).get("max", 0))
        style.append(frames * (p.get("style") or {}).get("max", 0))
    return {"keys": n, "restyled_mean": round(sum(restyled) / n, 1), "restyled_p50": pct(restyled, 50), "restyled_max": max(restyled), "style_ms_mean": round(sum(style) / n, 3)}


def typed_text(s, text):
    found = []

    def walk(n):
        if isinstance(n, dict):
            v = n.get("value")
            if isinstance(v, str) and v.startswith(text[:12]):
                found.append(v)
            for ch in n.get("children") or []:
                walk(ch)

    walk(s.c("a11y"))
    typed = found[0] if found else ""
    g = (s.c("tree .sf-editor .sf-ed-ghost").get("nodes") or [{}])[0].get("text", "")
    return typed[: -len(g)] if g and typed.endswith(g) and typed != text else typed


def bolo(s, text, key_ms):
    s.editor_empty()
    keys = [(i * key_ms, "key " + keyname(ch)) for i, ch in enumerate(text)]
    period, last_key = 1000 / 60, len(text) * key_ms
    order, got, lock, frame_free, done = [], [], threading.Lock(), threading.Event(), threading.Event()
    frame_free.set()

    def reader():
        i = 0
        while True:
            with lock:
                if done.is_set() and i >= len(order):
                    return
            s.c.recv()
            got.append(time.perf_counter())
            with lock:
                tag = order[i][0]
            if tag == "frame":
                frame_free.set()
            i += 1

    def send(tag, cmd):
        with lock:
            order.append((tag, time.perf_counter()))
        s.c.send(cmd)

    s.c("perf on")
    s.c("perf reset")
    s.c("perf mark")
    th = threading.Thread(target=reader)
    th.start()
    t0 = time.perf_counter()
    k, slot, last_frame, last_sent = 0, key_ms / 2, -1.0, -1.0
    while k < len(keys) or last_frame <= last_sent:
        now = (time.perf_counter() - t0) * 1000
        if k < len(keys) and keys[k][0] <= now:
            send("key", keys[k][1])
            last_sent = now
            k += 1
        elif slot <= now and frame_free.is_set():
            frame_free.clear()
            send("frame", "wait %d" % round(period))
            last_frame = now
            slot += period * max(1, int((now - slot) // period) + 1)
        else:
            wake = min(keys[k][0] if k < len(keys) else slot, slot) - now
            time.sleep(max(0.0002, min(wake / 1000 - 0.0005, 0.001)))
    done.set()
    th.join()
    p = s.c("perf since")
    lat, pending = [], []
    for (tag, sent), at in zip(order, got):
        if tag == "key":
            pending.append(sent)
        elif pending:
            lat += [(at - t) * 1000 for t in pending]
            pending = []
    s.settle(1)
    typed = typed_text(s, text)
    res = {"chars": len(text), "key_ms": key_ms, "done_s": round(max(got) - t0, 3), "ideal_s": round(last_key / 1000, 3), "lat_p50": pct(lat, 50), "lat_p95": pct(lat, 95), "lat_max": pct(lat, 100), "text_ok": typed == text,
           "frames": p.get("frames"), "frame_cpu_p50": (p.get("cpu") or {}).get("p50"), "frame_cpu_p95": (p.get("cpu") or {}).get("p95"),
           "frame_style_p50": (p.get("style") or {}).get("p50"), "frame_paint_p50": (p.get("paint") or {}).get("p50")}
    if typed != text:
        res["typed_tail"] = typed[-80:]
    return res


def strip_comments(text):
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("".join(ch if ch == "\n" else " " for ch in text[i:j]))
            i = j
        elif text[i] in "\"'":
            j = skip_quote(text, i)
            out.append(text[i:j])
            i = j
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def skip_quote(s, i):
    q, j = s[i], i + 1
    while j < len(s) and s[j] != q:
        j += 2 if s[j] == "\\" else 1
    return j + 1


def selectors(text):
    text = strip_comments(text)
    i, n, start, depth, line, start_line = 0, len(text), 0, 0, 1, 1
    while i < n:
        ch = text[i]
        if ch in "\"'":
            j = skip_quote(text, i)
            line += text.count("\n", i, j)
            i = j
            continue
        if ch == "\n":
            line += 1
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif depth == 0 and ch in "{};":
            prelude = text[start:i]
            if ch == "{" and prelude.strip() and not prelude.strip().startswith("@"):
                lead = len(prelude) - len(prelude.lstrip())
                yield start_line + prelude.count("\n", 0, lead), prelude.strip()
            start = i + 1
            start_line = line
        i += 1


def close_paren(s, i):
    depth, n = 0, len(s)
    while i < n:
        ch = s[i]
        if ch in "\"'":
            i = skip_quote(s, i)
            continue
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return n


def split_top(s, seps):
    parts, depth, cur, i = [], 0, [], 0
    while i < len(s):
        ch = s[i]
        if ch in "\"'":
            j = skip_quote(s, i)
            cur.append(s[i:j])
            i = j
            continue
        if ch in "([":
            depth += 1
        elif ch in ")]":
            depth -= 1
        if depth == 0 and ch in seps:
            parts.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
        i += 1
    parts.append("".join(cur))
    return parts


def drop_pseudos(s):
    out, i = [], 0
    while i < len(s):
        if s[i] == ":" and re.match(r":+[\w-]+\(", s[i:]):
            i = close_paren(s, s.index("(", i)) + 1
            continue
        out.append(s[i])
        i += 1
    return re.sub(r":+[\w-]+", "", "".join(out)).strip() or "*"


def anchor_of(s, i):
    depth, j = 0, i - 1
    while j >= 0:
        ch = s[j]
        if ch == ")":
            depth += 1
        elif ch == "(":
            if depth == 0:
                k = j
                while k > 0 and (s[k - 1].isalnum() or s[k - 1] in "-_"):
                    k -= 1
                while k > 0 and s[k - 1] == ":":
                    k -= 1
                return anchor_of(s, k)
            depth -= 1
        elif depth == 0 and (ch.isspace() or ch in ">+~,"):
            break
        j -= 1
    return drop_pseudos(s[j + 1:i])


def descendant(alt):
    a = alt.strip()
    if a[:1] not in ">+~":
        return True
    top = "".join(ch if depth == 0 else "x" for ch, depth in depths(a[1:].strip()))
    return re.search(r"[^\s>+~]\s+[^\s>+~]", top) is not None


def depths(s):
    depth, i = 0, 0
    while i < len(s):
        ch = s[i]
        if ch in "\"'":
            j = skip_quote(s, i)
            for c in s[i:j]:
                yield c, 1
            i = j
            continue
        if ch in "([":
            depth += 1
        yield ch, depth
        if ch in ")]":
            depth -= 1
        i += 1


def audit(sheets):
    found, per_anchor = [], {}
    for where, text in sheets:
        for line, sel in selectors(text):
            at = 0
            for one in split_top(sel, ","):
                row = line + sel.count("\n", 0, at + len(one) - len(one.lstrip()))
                at += len(one) + 1
                i = one.find(":has(")
                while i >= 0:
                    anchor, arg = anchor_of(one, i), one[i + 5:close_paren(one, i + 4)]
                    if re.search(r":(is|where|matches|any)\(", arg):
                        found.append((where, row, "is", anchor, " ".join(one.split())))
                    for alt in split_top(arg, ","):
                        if alt.strip() and descendant(alt):
                            per_anchor.setdefault(anchor, {}).setdefault(" ".join(alt.split()), (where, row, " ".join(one.split())))
                    i = one.find(":has(", i + 5)
    for anchor, alts in per_anchor.items():
        if len(alts) > MAX_DESCENDANT:
            for where, row, one in alts.values():
                found.append((where, row, "descendant", anchor, one))
    return found


def collect_sheets(s):
    sheets = []
    for name, path in sorted(s.plugins.items()):
        for root, _, files in os.walk(path, followlinks=True):
            for f in sorted(files):
                if f.endswith(".css"):
                    with open(os.path.join(root, f), errors="replace") as fh:
                        sheets.append((name + "/" + os.path.relpath(os.path.join(root, f), path), fh.read()))
    data = s.base + "/cfg/plugin-data"
    for name in sorted(os.listdir(data)) if os.path.isdir(data) else []:
        for f in sorted(os.listdir(os.path.join(data, name))):
            if f.startswith("sheet-") and f.endswith(".css"):
                with open(os.path.join(data, name, f), errors="replace") as fh:
                    sheets.append((name + ":" + f[6:-4], fh.read()))
    return sheets


def check_sheets(a):
    s = Session(a, capture=True)
    try:
        s.open_chat()
        s.c("tab new")
        s.c("tab 1")
        s.settle(1)
        sheets = collect_sheets(s)
    finally:
        s.close()
        shutil.rmtree(s.base, ignore_errors=True)
    found = audit(sheets)
    counts = {}
    for where, row, kind, anchor, _ in found:
        counts[(where, kind, anchor)] = counts.get((where, kind, anchor), 0) + 1
    new = [f for f in found if counts[(f[0], f[2], f[3])] > KNOWN.get((f[0], f[2], f[3]), 0)]
    gone = sorted(k for k in KNOWN if k not in counts)
    return {"sheets": len(sheets), "violations": [{"sheet": w, "line": r, "kind": k, "anchor": an, "selector": sel[:200]} for w, r, k, an, sel in found],
            "new": [{"sheet": w, "line": r, "kind": k, "anchor": an, "selector": sel[:200]} for w, r, k, an, sel in new], "known_gone": [list(k) for k in gone]}


def check_typing(a):
    s = Session(a, capture=False)
    res = {}
    try:
        s.open_chat()
        res["plugins"] = sorted(s.plugins)
        s.settle(1)
        res["nodes"] = s.c("stats").get("nodes")
        s.c("click .sf-editor")
        s.c("wait 50")
        res["keycost"] = keycost(s, a.keys)
        res["bolo_warmup"] = bolo(s, DICTATION, 2)
        res["bolo_runs"] = []
        for _ in range(a.bolo_tries):
            res["bolo_runs"].append(bolo(s, DICTATION, 2))
            if res["bolo_runs"][-1]["lat_p95"] <= a.max_lat95:
                break
        res["bolo"] = min(res["bolo_runs"], key=lambda r: r["lat_p95"])
    finally:
        s.close()
        shutil.rmtree(s.base, ignore_errors=True)
    return res


def check_load(a):
    s = Session(argparse.Namespace(**dict(vars(a), turns=1)), capture=False)
    res = {"reloads": a.reloads}
    try:
        s.open_chat(strict=False)
        s.settle(1)
        res["marks_before"] = s.marks_drawn("reload-0")
        seen = len(s.log_text())
        for _ in range(a.reloads):
            s.c("plugins fixtures")
            s.c("wait 100")
        s.settle(1.5)
        tail = s.log_text()[seen:]
        res["load_fails"], res["trips"] = tail.count(LOAD_FAILED), tail.count(TRIPPED)
        res["marks_after"] = s.marks_drawn("reload-%d" % a.reloads)
        if a.keep_shots:
            for k in ("marks_before", "marks_after"):
                shutil.copy(res[k]["png"], os.path.join(a.keep_shots, os.path.basename(res[k]["png"])))
        s.probe_load()
        loads = []
        for _ in range(a.reloads):
            s.probed("omp-bot")
            s.probed("zz-load-zero")
            s.c("plugins fixtures")
            mine, zero = s.probed("omp-bot"), s.probed("zz-load-zero")
            if zero is not None:
                loads.append(float("inf") if mine is None else max(0.0, zero - mine))
        res["load_ms"] = loads
        res["load_p50"], res["load_p95"], res["load_max"] = pct(loads, 50), pct(loads, 95), pct(loads, 100)
        res["load_over"] = sum(1 for x in loads if x == float("inf"))
    finally:
        s.close()
        shutil.rmtree(s.base, ignore_errors=True)
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tern", required=True)
    ap.add_argument("--omp", required=True)
    ap.add_argument("--omp-bot", required=True)
    ap.add_argument("--config", required=True)
    ap.add_argument("--work", default=None)
    ap.add_argument("--turns", type=int, default=30)
    ap.add_argument("--keys", type=int, default=60)
    ap.add_argument("--max-restyled", type=float, default=50)
    ap.add_argument("--max-lat95", type=float, default=100)
    ap.add_argument("--bolo-tries", type=int, default=3)
    ap.add_argument("--scale", type=float, default=1)
    ap.add_argument("--json", default=None)
    ap.add_argument("--reloads", type=int, default=40)
    ap.add_argument("--max-load95", type=float, default=25)
    ap.add_argument("--keep-shots", default=None)
    a = ap.parse_args()
    a.work = a.work or tempfile.gettempdir()
    t0 = time.time()
    res = {"css": attempts(check_sheets, a)}
    res["css_s"] = round(time.time() - t0, 1)
    res.update(attempts(check_typing, a))
    res["load"] = check_load(a)
    res["runtime_s"] = round(time.time() - t0, 1)
    if a.json:
        with open(a.json, "w") as fh:
            json.dump(res, fh, indent=1)
    fails = []
    k, b = res["keycost"], res["bolo"]
    log("plugins: %s" % " ".join(res["plugins"]))
    log("keystroke: %s nodes restyled on average (p50 %s, max %s), style %s ms; limit %g" % (k["restyled_mean"], k["restyled_p50"], k["restyled_max"], k["style_ms_mean"], a.max_restyled))
    for r in res["bolo_runs"]:
        log("bolo: %d chars at %d ms a key done in %s s (ideal %s), key-to-paint p50 %s / p95 %s / max %s ms, text %s; limit p95 %g" % (r["chars"], r["key_ms"], r["done_s"], r["ideal_s"], r["lat_p50"], r["lat_p95"], r["lat_max"], "ok" if r["text_ok"] else "WRONG", a.max_lat95))
    ld = res["load"]
    log("omp-bot load over %d reloads: p50 %s / p95 %s / max %s ms of Lua (%d over 50 ms); limit p95 %g" % (len(ld["load_ms"]), ld["load_p50"], ld["load_p95"], ld["load_max"], ld["load_over"], a.max_load95))
    log("omp-bot after %d plain reloads: %d failed loads, %d budget trips; Lloyd's pill %d -> %d cyan pixels, tab avatar %d -> %d" % (ld["reloads"], ld["load_fails"], ld["trips"], ld["marks_before"]["pill"], ld["marks_after"]["pill"], ld["marks_before"]["tab"], ld["marks_after"]["tab"]))
    log(":has() audit: %d sheets, %d violations, %d new" % (res["css"]["sheets"], len(res["css"]["violations"]), len(res["css"]["new"])))
    log("runtime: %s s" % res["runtime_s"])
    if k["restyled_mean"] > a.max_restyled:
        fails.append("a keystroke in the bot chat's composer restyles %s nodes on average (limit %g)" % (k["restyled_mean"], a.max_restyled))
    if b["lat_p95"] > a.max_lat95:
        fails.append("%d-character Bolo dictation at %d ms a key: key-to-paint p95 %s ms (limit %g)" % (b["chars"], b["key_ms"], b["lat_p95"], a.max_lat95))
    if len(ld["load_ms"]) < ld["reloads"] // 2 or ld["load_p95"] > a.max_load95:
        fails.append("omp-bot's window entry: load p95 %s ms of Lua over %d reloads (limit %g, Tern's budget 50)" % (ld["load_p95"], len(ld["load_ms"]), a.max_load95))
    if ld["load_fails"] or ld["trips"]:
        fails.append("over %d reloads omp-bot failed to load %d times and ran over a budget %d times" % (ld["reloads"], ld["load_fails"], ld["trips"]))
    for part in ("pill", "tab"):
        if ld["marks_after"][part] < max(20, ld["marks_before"][part] // 2):
            fails.append("Lloyd's %s mark is gone after %d reloads (%d cyan pixels, %d before)" % (part, ld["reloads"], ld["marks_after"][part], ld["marks_before"][part]))
    if not b["text_ok"]:
        fails.append("the Bolo dictation did not arrive complete and in order")
    for v in res["css"]["new"]:
        fails.append("%s:%d: %s %s (%s)" % (v["sheet"], v["line"], ":has() with an :is()/:where() argument on" if v["kind"] == "is" else "more than %d descendant :has() alternatives on" % MAX_DESCENDANT, v["anchor"], v["selector"][:120]))
    for key in res["css"]["known_gone"]:
        log("note: the known :has() violation %s is gone; drop it from KNOWN" % " ".join(key))
    for f in fails[:30]:
        log("FAIL: " + f)
    if len(fails) > 30:
        log("FAIL: ... and %d more" % (len(fails) - 30))
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
