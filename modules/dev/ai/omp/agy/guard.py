#!@python@
import ctypes
import fcntl
import hashlib
import json
import os
import pwd
import re
import signal
import stat
import subprocess
import sys
import threading

REAL = "@real@"
SHA256 = "@sha256@"
FLAGS = {"--disable-telemetry": 0, "--dangerously-skip-permissions": 0, "--gemini-dir": 1, "--agent": 1}
MCP = json.loads(r"""@mcp@""")
MCP_NAME = "@mcpName@"
AGENT_NAME = "@agentName@"
AGENT_FILE = "@agentFile@"
AGENT_SHA256 = "@agentSha256@"
IDENTITIES = json.loads(r"""@identities@""")
TOOLS = set("@tools@".split())
ACCOUNTS_DIR = "@accounts@"
TOKEN = os.path.join("antigravity-cli", "antigravity-oauth-token")
ENV = {"HOME", "PATH", "LANG", "LANGUAGE", "TZ", "TERM", "USER", "LOGNAME", "SHELL", "TMPDIR", "SSL_CERT_FILE", "NIX_SSL_CERT_FILE", "SSH_TTY", "AGY_CLI_DISABLE_AUTO_UPDATE", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy"}
TOP = {"antigravity-cli", "config", "crest-login.json", "installation_id", "tmp", "history", "projects.json", "state.json"}
APP = {"agyhub_summaries.pb", "annotations", "antigravity-oauth-token", "bin", "brain", "builtin", "cache", "cli.log", "cli.log.tmp", "conversation_summaries.db", "conversations", "crashes", "daemon", "history.jsonl", "implicit", "installation_id", "jetbox_summaries_proto.pb", "jetski_state.pbtxt", "last_conversations.json", "log", "mcp", "onboarding.json", "persistent_terminals", "plugin_data"}
APP_TRANSIENT = re.compile(r"^antigravity-oauth-token\.tmp-[A-Za-z0-9]+$")
AGENTAPI = "@agentapi@"
APP |= {f"{db}{suffix}" for db in APP if db.endswith(".db") for suffix in ("-wal", "-shm", "-journal")}
CONFIG = {".migrated", "agents", "config.json", "default_project_id.txt", "mcp_config.json", "projects", "plugins"}
STOCK_CONFIG = [{}, {"plugins": {"swarm": {"enabled": True}}}]
WORKSPACE = {"AGENTS.md", "GEMINI.md", ".agents", ".agent", "_agents", "_agent", ".gemini"}
BRIDGE = re.compile(r"^/[^\0\n]*/agy-agent-[A-Za-z0-9_-]+/mcp\.sock$")
SHAPES = {
    "initialize": {"protocolVersion", "clientCapabilities", "clientInfo"},
    "authenticate": {"methodId"},
    "session/new": {"cwd", "mcpServers"},
    "session/load": {"sessionId", "cwd", "mcpServers"},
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
DIRS = []
CWDS = set()
ACCOUNTS = {}
HOME = []
LEDGER = []
PENDING = {}
LOADABLE = threading.Event()
INITIALIZED = threading.Event()
INIT_WAIT_S = 30
SESSION_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]{0,255}$")
LEDGER_KEEP = 4096
LEDGER_MAX = 1 << 20
DRAIN_S = 2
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


def accounts_dir():
    return os.path.join(pwd.getpwuid(os.getuid()).pw_dir, ACCOUNTS_DIR[2:]) if ACCOUNTS_DIR.startswith("~/") else ACCOUNTS_DIR


ACCOUNTS_DIR = accounts_dir()


def account_dirs():
    return {os.path.realpath(os.path.join(ACCOUNTS_DIR, name)): name for name in IDENTITIES} if ACCOUNTS_DIR else {}


def bot_of(d):
    name = ACCOUNTS.get(os.path.realpath(d)) if d else None
    return IDENTITIES[name] if name else None


def check_identity(d):
    want = bot_of(d)
    found = os.path.join(d, "GEMINI.md")
    if not want or not want["bot"]:
        return set()
    if not os.path.lexists(found):
        refuse(f"{found} is missing; {want['bot']}'s agy dir needs its identity file")
    real = os.path.realpath(found)
    digest = sha256_file(real) if os.path.isfile(real) else ""
    other = next((entry["bot"] for entry in IDENTITIES.values() if entry["sha256"] and entry["sha256"] == digest and entry["bot"] != want["bot"]), None)
    if other:
        refuse(f"{found} holds {other}'s identity, not {want['bot']}'s")
    if not real.startswith("/nix/store/") or digest != want["sha256"]:
        refuse(f"{found} is not the identity file finix generated for {want['bot']}")
    return {"GEMINI.md"}


def login_dir(d):
    real = os.path.realpath(d) if d and ACCOUNTS_DIR else None
    accounts = {entry["account"] for entry in IDENTITIES.values()}
    return next((a for a in sorted(accounts) if real == os.path.realpath(os.path.join(ACCOUNTS_DIR, a))), None) if real and not bot_of(d) else None


def refresh_of(path):
    try:
        with open(path, "rb") as fh:
            value = json.loads(fh.read())
    except (OSError, ValueError):
        return None
    stack = [value]
    while stack:
        item = stack.pop()
        if isinstance(item, dict):
            if isinstance(item.get("refresh_token"), str) and item["refresh_token"]:
                return item["refresh_token"]
            stack.extend(item.values())
        elif isinstance(item, list):
            stack.extend(item)
    return None


def token_source(d):
    want = bot_of(d)
    home = os.path.join(ACCOUNTS_DIR, want["account"]) if want else None
    if not want or os.path.realpath(home) == os.path.realpath(d):
        return None
    return os.path.join(home, TOKEN)


def check_token(d):
    src = token_source(d)
    dst = os.path.join(d, TOKEN)
    if not src or not os.path.isfile(src) or not os.path.isfile(dst):
        return "not compared"
    mine, theirs = refresh_of(dst), refresh_of(src)
    if mine and theirs and mine != theirs:
        refuse(f"{dst} holds another Google login than {bot_of(d)['account']}'s")
    return "same refresh token as the account's login" if mine and theirs else "not comparable: no refresh_token in one of the files"


def pull_token(d):
    src = token_source(d)
    if not src:
        return
    want = bot_of(d)
    dst = os.path.join(d, TOKEN)
    try:
        info = os.lstat(src)
    except FileNotFoundError:
        return
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
        refuse(f"{src} is not {want['account']}'s login token")
    try:
        have = os.lstat(dst)
    except FileNotFoundError:
        have = None
    check_token(d)
    if have and stat.S_ISREG(have.st_mode) and have.st_mtime_ns >= info.st_mtime_ns:
        return
    with open(src, "rb") as fh:
        data = fh.read()
    os.makedirs(os.path.dirname(dst), mode=0o700, exist_ok=True)
    tmp = f"{dst}.tmp-guard{os.getpid()}"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        os.write(fd, data)
        os.fsync(fd)
    finally:
        os.close(fd)
    os.utime(tmp, ns=(info.st_atime_ns, info.st_mtime_ns))
    os.replace(tmp, dst)


def ensure_agent(d):
    if not d:
        return
    if os.path.islink(d):
        refuse(f"{d} is a symlink")
    config = os.path.join(d, "config")
    agents = os.path.join(config, "agents")
    dst = os.path.join(agents, f"{AGENT_NAME}.md")
    for path in (d, config, agents):
        if os.path.lexists(path):
            info = os.lstat(path)
            if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
                refuse(f"{path} is not a stock agy directory")
        else:
            os.mkdir(path, 0o700)
    if os.path.lexists(dst):
        info = os.lstat(dst)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or sha256_file(dst) != AGENT_SHA256:
            refuse(f"{dst} is not the pinned {AGENT_NAME} agent file")
        return
    with open(AGENT_FILE, "rb") as fh:
        data = fh.read()
    if hashlib.sha256(data).hexdigest() != AGENT_SHA256:
        refuse(f"{AGENT_FILE} differs from build-time {AGENT_SHA256}")
    tmp = f"{dst}.tmp-guard{os.getpid()}"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        os.write(fd, data)
        os.fsync(fd)
    finally:
        os.close(fd)
    os.replace(tmp, dst)

def check_bin(path):
    if not os.path.lexists(path):
        return
    info = os.lstat(path)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        refuse(f"{path} is not agy's own shim directory")
    for name in sorted(os.listdir(path)):
        shim = os.path.join(path, name)
        info = os.lstat(shim)
        if name != "agentapi" or not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022:
            refuse(f"{shim} is not agy's agentapi shim")
        with open(shim, "rb") as fh, open(AGENTAPI, "rb") as want:
            if fh.read(4096) != want.read():
                refuse(f"{shim} differs from agy's agentapi shim for the pinned binary")


def check_empty_dir(path, reason):
    try:
        info = os.lstat(path)
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or os.listdir(path):
            refuse(reason)
    except FileNotFoundError:
        return


def check_gemini_dir(d, identity=False):
    if identity and bot_of(d) and bot_of(d)["bot"] and not os.path.isdir(d):
        refuse(f"{d} is a bot's agy dir but does not exist")
    if not os.path.isdir(d):
        return
    for name in sorted(set(os.listdir(d)) - TOP - (check_identity(d) if identity else set())):
        refuse(f"{d}/{name} is not a stock agy file")
    config = os.path.join(d, "config")
    if os.path.isdir(config):
        for name in sorted(set(os.listdir(config)) - CONFIG):
            refuse(f"{config}/{name} is not a stock agy file")
        agents_dir = os.path.join(config, "agents")
        if os.path.lexists(agents_dir):
            if os.path.islink(agents_dir) or not os.path.isdir(agents_dir):
                refuse(f"{agents_dir} is not a stock agents directory")
            for rel in files_under(agents_dir):
                full = os.path.join(agents_dir, rel)
                if rel != f"{AGENT_NAME}.md" or os.path.islink(full) or not os.path.isfile(full) or sha256_file(full) != AGENT_SHA256:
                    refuse(f"{full} is not the pinned {AGENT_NAME} agent file")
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
            if not APP_TRANSIENT.match(name):
                refuse(f"{app}/{name} is not a stock agy file")
        check_bin(os.path.join(app, "bin"))
        check_empty_dir(os.path.join(app, "daemon"), f"{app}/daemon holds agy shared-server daemon state outside agy-guard")
        pt = os.path.join(app, "persistent_terminals")
        try:
            info = os.lstat(pt)
            if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
                refuse(f"{pt} is not agy's persistent_terminals directory")
        except FileNotFoundError:
            pass
        for rel in files_under(os.path.join(app, "plugin_data")):
            refuse(f"{app}/plugin_data/{rel} is plugin data agy would load")
        mcp = os.path.join(app, "mcp")
        if os.path.isdir(mcp):
            for name in sorted(set(os.listdir(mcp)) - {MCP_NAME}):
                refuse(f"{mcp}/{name} holds tool schemas of an MCP server other than {MCP_NAME}")
            for rel in files_under(os.path.join(mcp, MCP_NAME)):
                if "/" in rel or not rel.endswith(".json") or rel[:-5] not in TOOLS:
                    refuse(f"{mcp}/{MCP_NAME}/{rel} is not one of {MCP_NAME}'s agy tools")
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
        if not want or not isinstance(command, str) or not command.startswith("/nix/store/") or os.path.realpath(command) != command or not os.path.isfile(command) or sha256_file(command) != want:
            return f"MCP server {entry.get('name')!r}"
        args = entry.get("args")
        if not isinstance(args, list) or len(args) != 1 or not isinstance(args[0], str) or not BRIDGE.match(args[0]) or entry.get("env") != []:
            return f"MCP server {entry.get('name')!r} arguments"
        try:
            sock, parent = os.lstat(args[0]), os.lstat(os.path.dirname(args[0]))
        except OSError:
            return f"MCP server {entry.get('name')!r} socket"
        if not stat.S_ISSOCK(sock.st_mode) or sock.st_uid != os.getuid() or sock.st_mode & 0o077 or not stat.S_ISDIR(parent.st_mode) or parent.st_uid != os.getuid() or parent.st_mode & 0o077:
            return f"MCP server {entry.get('name')!r} socket"
    return None


def ledger_path(d):
    return f"{os.path.realpath(d)}.sessions"


def read_ledger(path, owner_dir):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except FileNotFoundError:
        return []
    except OSError:
        refuse(f"{path} is not agy-guard's own session ledger (a symlink or unreadable)")
    with os.fdopen(fd, "rb") as fh:
        info = os.fstat(fh.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            refuse(f"{path} is not agy-guard's own session ledger (not a plain file)")
        if info.st_uid != os.getuid():
            refuse(f"{path} is not agy-guard's own session ledger (owned by another user)")
        if stat.S_IMODE(info.st_mode) != 0o600:
            refuse(f"{path} is not agy-guard's own session ledger (mode {stat.S_IMODE(info.st_mode):o}, not 600)")
        data = fh.read(LEDGER_MAX + 1)
    if len(data) > LEDGER_MAX:
        refuse(f"{path} is larger than agy-guard ever writes")
    ids = []
    for line in data.decode("utf-8", "replace").splitlines():
        try:
            entry = parse(line)
        except ValueError:
            refuse(f"{path} holds a line agy-guard did not write")
        if not isinstance(entry, dict) or set(entry) != {"sessionId", "geminiDir"} or entry["geminiDir"] != owner_dir or not isinstance(entry["sessionId"], str) or not SESSION_ID.match(entry["sessionId"]):
            refuse(f"{path} holds a line agy-guard did not write")
        ids.append(entry["sessionId"])
    return ids


def record_session(session_id):
    if not isinstance(session_id, str) or not SESSION_ID.match(session_id):
        return
    path, owner_dir = LEDGER
    ids = read_ledger(path, owner_dir)
    if session_id in ids:
        return
    lines = "".join(json.dumps({"sessionId": sid, "geminiDir": owner_dir}) + "\n" for sid in (ids + [session_id])[-LEDGER_KEEP:])
    tmp = f"{path}.tmp"
    if os.path.lexists(tmp):
        os.unlink(tmp)
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    try:
        os.fchmod(fd, 0o600)
        os.write(fd, lines.encode())
        os.fsync(fd)
    finally:
        os.close(fd)
    os.rename(tmp, path)


def load_problem(params):
    if not SHAPES["session/load"] <= set(params) or not isinstance(params.get("cwd"), str):
        return "session/load without sessionId, cwd and mcpServers"
    if "initialize" in PENDING.values():
        INITIALIZED.wait(INIT_WAIT_S)
    if not LOADABLE.is_set():
        return "session/load while agy did not advertise loadSession"
    problem = mcp_problem(params.get("mcpServers"))
    if problem:
        return problem
    path, owner_dir = LEDGER
    if params.get("sessionId") not in read_ledger(path, owner_dir):
        return "session/load of a session agy-guard did not see agy create for this --gemini-dir"
    return None


def parse_args(argv):
    if not argv or argv[0] != "acp":
        refuse("only `agy acp` is allowed")
    gemini_dir = None
    i = 1
    while i < len(argv):
        flag, eq, inline = argv[i].partition("=")
        if flag not in FLAGS:
            refuse(f"flag {flag} is not allowed")
        if eq and not inline:
            refuse(f"flag {flag} has an empty value")
        if FLAGS[flag] and not inline:
            i += 1
            if i >= len(argv):
                refuse(f"flag {flag} needs a value")
            inline = argv[i]
        if FLAGS[flag] and not inline:
            refuse(f"flag {flag} has an empty value")
        if not FLAGS[flag] and eq:
            refuse(f"flag {flag} takes no value")
        if flag == "--gemini-dir":
            gemini_dir = os.path.abspath(inline)
        if flag == "--agent" and inline != AGENT_NAME:
            refuse(f"agent {inline!r} is not allowed")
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


def unique(pairs):
    keys = [key for key, _ in pairs]
    if len(keys) != len(set(keys)):
        raise ValueError("duplicate key")
    return dict(pairs)


def no_constant(name):
    raise ValueError(f"constant {name}")


def response_problem(msg):
    if "id" not in msg or ("result" in msg) == ("error" in msg):
        return "a malformed response"
    if "error" in msg:
        error = msg["error"]
        return None if isinstance(error, dict) and set(error) <= {"code", "message"} and isinstance(error.get("code"), int) and isinstance(error.get("message"), str) else "an error response"
    outcome = msg["result"].get("outcome") if isinstance(msg["result"], dict) and set(msg["result"]) == {"outcome"} else None
    if outcome == {"outcome": "cancelled"} or isinstance(outcome, dict) and set(outcome) == {"outcome", "optionId"} and outcome["outcome"] == "selected" and isinstance(outcome["optionId"], str):
        return None
    return "a response that is not a permission outcome"


def check_global_agents(home):
    if os.path.lexists(os.path.join(home, ".agents")):
        refuse(f"{home}/.agents holds global agy customizations")


def recheck():
    for d in DIRS:
        check_gemini_dir(d, identity=d == DIRS[-1])
    check_global_agents(HOME[0])
    check_workspace(os.getcwd(), ALLOWED)
    for cwd in sorted(CWDS):
        check_workspace(cwd, ALLOWED)


def parse(line):
    return json.loads(line, object_pairs_hook=unique, parse_constant=no_constant)


def acp_problem(line):
    try:
        msg = parse(line)
    except ValueError:
        return "a line that is not strict JSON"
    if not isinstance(msg, dict) or msg.get("jsonrpc") != "2.0" or set(msg) - {"jsonrpc", "id", "method", "params", "result", "error"}:
        return "a message outside JSON-RPC 2.0"
    key = hidden_key(msg)
    if key:
        return f"field {key}"
    if "method" not in msg:
        return response_problem(msg)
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
    problem = load_problem(params) if method == "session/load" else None
    if problem:
        return problem
    if method in ("session/new", "session/load"):
        CWDS.add(os.path.realpath(str(params.get("cwd", "/"))))
        check_workspace(str(params.get("cwd", "/")), ALLOWED)
    if method in ("initialize", "session/new") and "id" in msg:
        PENDING[json.dumps(msg["id"])] = method
    if method == "session/set_config_option" and params.get("configId") not in ("model", "thought_level"):
        return f"configId {params.get('configId')}"
    if method == "session/prompt":
        recheck()
        blocks = params.get("prompt")
        if not isinstance(blocks, list) or not all(isinstance(b, dict) and b.get("type") in BLOCKS and not set(b) - BLOCKS[b["type"]] for b in blocks):
            return "session/prompt content"
        if any(b.get("type") == "text" and any(text in str(b.get("text", "")) for text in IDENTITY_TEXTS) for b in blocks):
            return "session/prompt carrying a bot's identity text"
    return None


def observe(line):
    try:
        msg = json.loads(line)
    except ValueError:
        return
    if not isinstance(msg, dict) or "method" in msg or "id" not in msg:
        return
    try:
        method = PENDING.pop(json.dumps(msg["id"]), None)
    except TypeError:
        return
    result = msg.get("result")
    if not isinstance(result, dict) or "error" in msg:
        return
    if method == "initialize":
        INITIALIZED.set()
        caps = result.get("agentCapabilities")
        if isinstance(caps, dict) and caps.get("loadSession") is True:
            LOADABLE.set()
    if method == "session/new":
        record_session(result.get("sessionId"))


def forward(source):
    out = sys.stdout.buffer
    for line in iter(source.readline, b""):
        observe(line)
        if out is None:
            continue
        try:
            out.write(line)
            out.flush()
        except BrokenPipeError:
            out = None


def preflight(argv):
    gemini_dir, cwds, i = None, [], 0
    while i < len(argv):
        if argv[i] not in ("--gemini-dir", "--cwd") or i + 1 >= len(argv) or not argv[i + 1]:
            refuse("usage: agy --check [--gemini-dir DIR] [--cwd DIR]...", 2)
        if argv[i] == "--gemini-dir":
            gemini_dir = os.path.abspath(argv[i + 1])
        else:
            cwds.append(argv[i + 1])
        i += 2
    home = os.environ.get("HOME") or os.path.expanduser("~")
    with open(REAL, "rb") as fh:
        digest = hashlib.file_digest(fh, "sha256").hexdigest()
    if digest != SHA256:
        refuse(f"{REAL} sha256 {digest} is not the build-time {SHA256}")
    ACCOUNTS.update(account_dirs())
    dirs = [os.path.join(home, ".gemini")] + ([gemini_dir] if gemini_dir else [])
    DIRS.extend(dirs)
    HOME.append(home)
    ALLOWED.update(os.path.realpath(d) for d in dirs)
    CWDS.update(os.path.realpath(cwd) for cwd in cwds)
    for d in dirs:
        check_gemini_dir(d, identity=d == gemini_dir)
    check_global_agents(home)
    for cwd in sorted(CWDS):
        check_workspace(cwd, ALLOWED)
    read_ledger(ledger_path(gemini_dir or dirs[0]), os.path.realpath(gemini_dir or dirs[0]))
    want = bot_of(gemini_dir)
    if login_dir(gemini_dir):
        refuse(f"{gemini_dir} holds Google account {login_dir(gemini_dir)}'s login for the bots' dirs; agy never runs in it", 77)
    compared = check_token(gemini_dir) if want else ""
    token = (f"present, {compared}" if os.path.isfile(os.path.join(gemini_dir, TOKEN)) else "absent; agy-guard copies it from " + (token_source(gemini_dir) or "nowhere") + " at spawn") if want else ""
    bot = f" ({want['bot'] + chr(39) + 's' if want['bot'] else 'the interactive sessions' + chr(39)} dir on Google account {want['account']}, lock {os.path.realpath(gemini_dir)}.lock, login token {token})" if want else ""
    print(f"agy-guard: check passed: {', '.join(dirs)}{bot}; ~/.agents absent; workspaces {', '.join(sorted(CWDS)) or 'none'}")
    sys.exit(0)


def main():
    argv = sys.argv[1:]
    if argv[:1] == ["--check"]:
        preflight(argv[1:])
    gemini_dir = parse_args(argv)
    home = os.environ.get("HOME") or os.path.expanduser("~")
    with open(REAL, "rb") as fh:
        digest = hashlib.file_digest(fh, "sha256").hexdigest()
    if digest != SHA256:
        refuse(f"{REAL} sha256 {digest} is not the build-time {SHA256}")
    ACCOUNTS.update(account_dirs())
    want = bot_of(gemini_dir)
    if not want and (os.environ.get("AGY_LOGIN") or os.environ.get("PI_AGY_BOT")):
        refuse("routed sessions require a configured agy dir")
    if want and os.environ.get("PI_AGY_ACCOUNTS", want["account"]) != want["account"]:
        refuse(f"PI_AGY_ACCOUNTS must name only {want['account']}")
    if "--dangerously-skip-permissions" in argv and not want:
        refuse("--dangerously-skip-permissions is only for a configured agy dir")
    if want and (os.environ.get("PI_AGY_BOT") or not want["bot"]) and os.environ.get("PI_AGY_BOT", "") != want["bot"]:
        refuse(f"{gemini_dir} is {want['bot'] + chr(39) + 's' if want['bot'] else 'the interactive sessions' + chr(39)} agy dir, not {os.environ.get('PI_AGY_BOT') or 'an interactive session'}'s")
    if want and os.environ.get("AGY_LOGIN") and os.environ["AGY_LOGIN"] != want["account"]:
        refuse(f"{gemini_dir} is {want['bot'] + chr(39) + 's' if want['bot'] else 'the interactive sessions' + chr(39)} dir on Google account {want['account']}, not {os.environ['AGY_LOGIN']}")
    if login_dir(gemini_dir):
        refuse(f"{gemini_dir} holds Google account {login_dir(gemini_dir)}'s login for the bots' dirs; agy never runs in it")
    for entry in IDENTITIES.values():
        if not entry["path"]:
            continue
        with open(entry["path"], encoding="utf-8") as fh:
            text = fh.read().strip()
        if text:
            IDENTITY_TEXTS.append(text)
    dirs = [os.path.join(home, ".gemini")] + ([gemini_dir] if gemini_dir else [])
    DIRS.extend(dirs)
    for d in dirs:
        check_gemini_dir(d, identity=d == gemini_dir)
    HOME.append(home)
    check_global_agents(home)
    ALLOWED.update(os.path.realpath(d) for d in dirs)
    check_workspace(os.getcwd(), ALLOWED)
    lock = open(f"{os.path.realpath(gemini_dir or dirs[0])}.lock", "a")
    try:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        refuse(f"{lock.name} is held by another agy", 75)
    LEDGER.extend([ledger_path(gemini_dir or dirs[0]), os.path.realpath(gemini_dir or dirs[0])])
    read_ledger(*LEDGER)
    pull_token(gemini_dir)
    if "--agent" in argv or any(arg.startswith("--agent=") for arg in argv):
        ensure_agent(gemini_dir)
    env = {k: v for k, v in os.environ.items() if k in ENV or k.startswith("LC_") or k == "XDG_RUNTIME_DIR"}
    libc = ctypes.CDLL(None, use_errno=True)
    guard = os.getpid()

    def die_with_guard():
        libc.prctl(1, signal.SIGKILL)
        if os.getppid() != guard:
            os._exit(1)

    child = subprocess.Popen([REAL, *argv], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env, preexec_fn=die_with_guard)
    CHILD.append(child)
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, lambda *_: child.terminate())
    forwarder = threading.Thread(target=forward, args=(child.stdout,), daemon=True)
    forwarder.start()

    def finish():
        code = child.wait()
        forwarder.join(DRAIN_S)
        os._exit(status(code))

    threading.Thread(target=finish, daemon=True).start()
    for line in sys.stdin.buffer:
        if not line.strip():
            continue
        problem = acp_problem(line)
        if problem:
            refuse(f"ACP message with non-stock {problem}")
        try:
            child.stdin.write(json.dumps(parse(line), ensure_ascii=True).encode() + b"\n")
            child.stdin.flush()
        except BrokenPipeError:
            break
    try:
        child.stdin.close()
    except BrokenPipeError:
        pass
    finish()


def status(code):
    return code if code >= 0 else 128 - code


main()
