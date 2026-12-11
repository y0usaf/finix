#!@python@
import fcntl
import hashlib
import json
import os
import re
import signal
import subprocess
import sys
import threading

REAL = "@real@"
SHA256 = "@sha256@"
FLAGS = {"--disable-telemetry": 0, "--dangerously-skip-permissions": 0, "--gemini-dir": 1}
MCP = json.loads(r"""@mcp@""")
IDENTITIES = json.loads(r"""@identities@""")
ENV = {"HOME", "PATH", "LANG", "LANGUAGE", "TZ", "TERM", "USER", "LOGNAME", "SHELL", "TMPDIR", "SSL_CERT_FILE", "NIX_SSL_CERT_FILE", "SSH_TTY", "AGY_CLI_DISABLE_AUTO_UPDATE", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy"}
TOP = {"antigravity-cli", "config", "crest-login.json", "installation_id", "tmp", "history", "projects.json", "state.json"}
APP = {"annotations", "antigravity-oauth-token", "brain", "builtin", "cache", "cli.log", "conversation_summaries.db", "conversations", "crashes", "history.jsonl", "implicit", "installation_id", "jetbox_summaries_proto.pb", "jetski_state.pbtxt", "log", "mcp", "plugin_data"}
CONFIG = {".migrated", "config.json", "mcp_config.json", "projects", "plugins"}
STOCK_CONFIG = [{}, {"plugins": {"swarm": {"enabled": True}}}]
WORKSPACE = {"AGENTS.md", "GEMINI.md", ".agents", ".gemini"}
SHAPES = {
    "initialize": {"protocolVersion", "clientCapabilities", "clientInfo"},
    "authenticate": {"methodId"},
    "session/new": {"cwd", "mcpServers"},
    "session/prompt": {"sessionId", "prompt"},
    "session/cancel": {"sessionId"},
    "session/set_model": {"sessionId", "modelId"},
    "session/set_mode": {"sessionId", "modeId"},
    "session/set_config_option": {"sessionId", "configId", "value"},
}
BLOCKS = {"text": {"type", "text"}, "image": {"type", "data", "mimeType"}}
CHILD = []
ALLOWED = set()
IDENTITY_TEXTS = []
HIDDEN = re.compile(r"^_|system.?prompt|instruction|persona|rules?$|agents?$|skills?$|hooks?$", re.I)


def refuse(reason, code=77):
    for child in CHILD:
        child.kill()
    sys.stderr.write(f"agy-guard: refused: {reason}\n")
    sys.stderr.flush()
    os._exit(code)


def files_under(path):
    for root, _, names in os.walk(path):
        for name in names:
            yield os.path.relpath(os.path.join(root, name), path)


def read_json(path):
    with open(path, "rb") as fh:
        text = fh.read().strip()
    return json.loads(text) if text else {}


def sha256_file(path):
    with open(path, "rb") as fh:
        return hashlib.file_digest(fh, "sha256").hexdigest()


def check_identity(d):
    want = IDENTITIES.get(os.path.basename(d))
    found = os.path.join(d, "GEMINI.md")
    if not want:
        return set()
    if not os.path.lexists(found):
        refuse(f"{found} is missing; this bot's agy account needs its identity file")
    real = os.path.realpath(found)
    if not real.startswith("/nix/store/") or sha256_file(real) != want["sha256"]:
        refuse(f"{found} is not the identity file finix generated for this account")
    return {"GEMINI.md"}


def check_gemini_dir(d, identity=False):
    if not os.path.isdir(d):
        return
    for name in sorted(set(os.listdir(d)) - TOP - (check_identity(d) if identity else set())):
        refuse(f"{d}/{name} is not a stock agy file")
    config = os.path.join(d, "config")
    if os.path.isdir(config):
        for name in sorted(set(os.listdir(config)) - CONFIG):
            refuse(f"{config}/{name} is not a stock agy file")
        for rel in files_under(os.path.join(config, "plugins")):
            refuse(f"{config}/plugins/{rel} is a plugin agy would load")
        for rel in files_under(os.path.join(config, "projects")):
            if "/" in rel or not rel.endswith(".json"):
                refuse(f"{config}/projects/{rel} is not a stock agy file")
        if os.path.exists(os.path.join(config, "config.json")) and read_json(os.path.join(config, "config.json")) not in STOCK_CONFIG:
            refuse(f"{config}/config.json differs from agy's stock settings")
        if os.path.exists(os.path.join(config, "mcp_config.json")) and read_json(os.path.join(config, "mcp_config.json")).get("mcpServers"):
            refuse(f"{config}/mcp_config.json adds MCP servers")
    app = os.path.join(d, "antigravity-cli")
    if os.path.isdir(app):
        for name in sorted(set(os.listdir(app)) - APP):
            refuse(f"{app}/{name} is not a stock agy file")
        for rel in files_under(os.path.join(app, "plugin_data")):
            refuse(f"{app}/plugin_data/{rel} is plugin data agy would load")
        builtin = os.path.join(app, "builtin")
        if os.path.isdir(builtin):
            manifest = os.path.join(builtin, ".manifest")
            listed = set(open(manifest).read().split()) if os.path.exists(manifest) else set()
            for rel in files_under(builtin):
                if rel not in listed | {".manifest", ".checksum"}:
                    refuse(f"{builtin}/{rel} is not in agy's builtin manifest")


def check_workspace(cwd, allowed):
    path = os.path.realpath(cwd)
    while True:
        for name in sorted(WORKSPACE):
            found = os.path.join(path, name)
            if os.path.lexists(found) and os.path.realpath(found) not in allowed:
                refuse(f"{found} would feed agy's prompt from its workspace")
        if path == "/" or os.path.lexists(os.path.join(path, ".git")):
            return
        path = os.path.dirname(path)


def mcp_problem(servers):
    if not isinstance(servers, list):
        return "session/new mcpServers"
    for entry in servers:
        if not isinstance(entry, dict) or set(entry) != {"name", "command", "args", "env"}:
            return "session/new mcpServers entry"
        want = MCP.get(entry.get("name"))
        command = entry.get("command")
        if not want or not isinstance(command, str) or not os.path.isfile(command) or sha256_file(os.path.realpath(command)) != want:
            return f"MCP server {entry.get('name')!r}"
        args = entry.get("args")
        if not isinstance(args, list) or len(args) != 1 or not str(args[0]).isdigit() or entry.get("env") != []:
            return f"MCP server {entry.get('name')!r} arguments"
    return None


def parse_args(argv):
    if not argv or argv[0] != "acp":
        refuse("only `agy acp` is allowed")
    gemini_dir = None
    i = 1
    while i < len(argv):
        flag, _, inline = argv[i].partition("=")
        if flag not in FLAGS:
            refuse(f"flag {flag} is not allowed")
        if FLAGS[flag] and not inline:
            i += 1
            if i >= len(argv):
                refuse(f"flag {flag} needs a value")
            inline = argv[i]
        if flag == "--gemini-dir":
            gemini_dir = os.path.abspath(inline)
        i += 1
    return gemini_dir


def hidden_key(value):
    if isinstance(value, dict):
        for key, item in value.items():
            if HIDDEN.search(key):
                return key
            found = hidden_key(item)
            if found:
                return found
    if isinstance(value, list):
        for item in value:
            found = hidden_key(item)
            if found:
                return found
    return None


def acp_problem(line):
    try:
        msg = json.loads(line)
    except ValueError:
        return "a line that is not JSON"
    if not isinstance(msg, dict) or msg.get("jsonrpc") != "2.0" or set(msg) - {"jsonrpc", "id", "method", "params", "result", "error"}:
        return "a message outside JSON-RPC 2.0"
    key = hidden_key(msg)
    if key:
        return f"field {key}"
    if "method" not in msg:
        return None if "id" in msg and ("result" in msg) != ("error" in msg) else "a malformed response"
    method, params = msg["method"], msg.get("params", {})
    if method not in SHAPES or not isinstance(params, dict) or "result" in msg or "error" in msg:
        return f"method {method}"
    extra = set(params) - SHAPES[method]
    if extra:
        return f"{method} field {sorted(extra)[0]}"
    if method == "initialize":
        caps, info = params.get("clientCapabilities", {}), params.get("clientInfo", {})
        if not isinstance(caps, dict) or set(caps) - {"fs", "terminal"} or not isinstance(caps.get("fs", {}), dict) or set(caps.get("fs", {})) - {"readTextFile", "writeTextFile"}:
            return "initialize clientCapabilities"
        if not isinstance(info, dict) or set(info) - {"name", "title", "version"}:
            return "initialize clientInfo"
    if method == "session/new" and mcp_problem(params.get("mcpServers")):
        return mcp_problem(params.get("mcpServers"))
    if method == "session/new":
        check_workspace(str(params.get("cwd", "/")), ALLOWED)
    if method == "session/set_config_option" and params.get("configId") not in ("model", "thought_level"):
        return f"configId {params.get('configId')}"
    if method == "session/prompt":
        blocks = params.get("prompt")
        if not isinstance(blocks, list) or not all(isinstance(b, dict) and b.get("type") in BLOCKS and not set(b) - BLOCKS[b["type"]] for b in blocks):
            return "session/prompt content"
        if any(b.get("type") == "text" and any(text in str(b.get("text", "")) for text in IDENTITY_TEXTS) for b in blocks):
            return "session/prompt carrying a bot's identity text"
    return None


def main():
    argv = sys.argv[1:]
    gemini_dir = parse_args(argv)
    home = os.environ.get("HOME") or os.path.expanduser("~")
    with open(REAL, "rb") as fh:
        digest = hashlib.file_digest(fh, "sha256").hexdigest()
    if digest != SHA256:
        refuse(f"{REAL} sha256 {digest} is not the build-time {SHA256}")
    if "--dangerously-skip-permissions" in argv and os.path.basename(gemini_dir or "") not in IDENTITIES:
        refuse("--dangerously-skip-permissions is only for a bot's own agy account")
    for entry in IDENTITIES.values():
        with open(entry["path"], encoding="utf-8") as fh:
            text = fh.read().strip()
        if text:
            IDENTITY_TEXTS.append(text)
    dirs = [os.path.join(home, ".gemini")] + ([gemini_dir] if gemini_dir else [])
    for d in dirs:
        check_gemini_dir(d, identity=d == gemini_dir)
    if os.path.lexists(os.path.join(home, ".agents")):
        refuse(f"{home}/.agents holds global agy customizations")
    ALLOWED.update(os.path.realpath(d) for d in dirs)
    check_workspace(os.getcwd(), ALLOWED)
    lock = open(f"{gemini_dir or dirs[0]}.lock", "a")
    try:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        refuse(f"{lock.name} is held by another agy", 75)
    env = {k: v for k, v in os.environ.items() if k in ENV or k.startswith(("LC_", "XDG_"))}
    child = subprocess.Popen([REAL, *argv], stdin=subprocess.PIPE, env=env)
    CHILD.append(child)
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, lambda *_: child.terminate())
    threading.Thread(target=lambda: os._exit(status(child.wait())), daemon=True).start()
    for line in sys.stdin.buffer:
        if not line.strip():
            continue
        problem = acp_problem(line)
        if problem:
            refuse(f"ACP message with non-stock {problem}")
        try:
            child.stdin.write(line if line.endswith(b"\n") else line + b"\n")
            child.stdin.flush()
        except BrokenPipeError:
            break
    try:
        child.stdin.close()
    except BrokenPipeError:
        pass
    os._exit(status(child.wait()))


def status(code):
    return code if code >= 0 else 128 - code


main()
