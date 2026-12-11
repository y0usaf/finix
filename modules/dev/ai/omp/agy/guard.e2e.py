import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

MARK = re.compile(r"\bagy\b|antigravity|gemini-dir|PI_AGY_PATH", re.I)
NIX_MARK = re.compile(r"PI_AGY_PATH|_agy\.nix|agyDir|antigravity-acp|antigravity-cli|\.gemini\b|gemini-dir|AUTH_ROUTER_ACP_DIR|omp-agy")
FORBID = re.compile(r"""system[\s_.-]*prompt|\b_meta\b|config/agents|agents/|["'](?:agents|rules|skills|hooks|plugins)["']|\bagents\.json|writeAgentDefinition|--agent\b|GEMINI\.md|AGENTS\.md|\bskills?\b|rules\.json|hooks\.json|\bpersona\b|\binstructions?\b|excludeDefaultComponents|inheritCustomizations|mainAgent|\.agents\b""", re.I)
RAW = re.compile(r"libexec/agy|agy-unwrapped|agy[\w.]*\.unwrapped|_agy\.nix.*\)\.unwrapped|antigravity-cli/\d|cli_linux_x64")
GUARD = {"dev/ai/omp/agy/guard.py", "dev/ai/omp/agy/guard.e2e.py", "dev/ai/omp/agy/elf-same.py"}
WHOLE = re.compile(r"^dev/ai/omp/agy/|^dev/ai/omp/_agy\.nix$|^hosts/[^/]+/agy\.nix$")
CODE = (".ts", ".js", ".mjs", ".py", ".sh", ".luau", ".lua", ".nix")
EXT = "dev/ai/omp/agy/extension.ts"
BUILDERS = ("function llmBlocks(", "export function turnInput(", "#prompt(step: NativeStep")
STRING_OPS = re.compile(r"""`|\.concat\(|\.join\(|\.replace(?:All)?\(|\.trim\w*\(|\.pad(?:Start|End)\(|\.repeat\(|\.unshift\(|\.splice\(|\+\s*["'`]|["'`]\s*\+|\btext\s*\+|\+\s*[\w.]*text\b|\.\.\.\s*\[""")
LITERALS = {"text", "image", "string", "assistant", "user", "Antigravity CLI session is unavailable"}
BOX_AGY = re.compile(r"agy\.ts|_agy\.nix|PI_AGY_PATH|AUTH_ROUTER_ACP_DIR|antigravity-acp|agyDir")
SEND = 'step.prompt = rpc.request("session/prompt", { sessionId: session.id, prompt });'


def block(text, start):
    at = text.find(start)
    if at < 0:
        return None
    open_at = text.index("{", text.index(")", at))
    depth = 0
    for end in range(open_at, len(text)):
        depth += {"{": 1, "}": -1}.get(text[end], 0)
        if depth == 0:
            return text[at:end + 1]
    return text[at:]


def verbatim_problems(text):
    hits = []
    for start in BUILDERS:
        body = block(text, start)
        if body is None:
            hits.append(f"{EXT}: {start} is gone; agy's prompt must be built only by llmBlocks/turnInput/#prompt")
            continue
        for line in body.splitlines():
            literal = next((lit for lit in re.findall(r'"([^"\\]*)"', line) if lit not in LITERALS), None)
            if STRING_OPS.search(line) or literal is not None and line.strip() != SEND:
                hits.append(f"{EXT}: builds strings around agy's prompt content in {start.split('(')[0]}: {line.strip()[:120]}")
            if start.startswith("#prompt") and re.search(r"\bprompt\s*=(?!=)", line) and line.strip() not in ("const { prompt } = turn;", SEND):
                hits.append(f"{EXT}: rewrites the prompt in #prompt: {line.strip()[:120]}")
    sends = [line.strip() for line in text.splitlines() if 'request("session/prompt"' in line or "request('session/prompt'" in line]
    if sends != [SEND]:
        hits.append(f"{EXT}: session/prompt must be sent exactly once as `{SEND}`, found {sends}")
    body = block(text, BUILDERS[2]) or ""
    if "assertVerbatim(prompt, turn.originals);" not in body or body.find("assertVerbatim(prompt, turn.originals);") > body.find(SEND):
        hits.append(f"{EXT}: #prompt must call assertVerbatim(prompt, turn.originals) before sending session/prompt")
    return hits


def scan(src):
    hits = []
    for root, _, names in os.walk(src):
        for name in names:
            path = os.path.join(root, name)
            rel = os.path.relpath(path, src)
            if not name.endswith(CODE) or rel in GUARD:
                continue
            text = open(path, encoding="utf-8", errors="replace").read()
            if rel == EXT:
                hits += verbatim_problems(text)
            whole = WHOLE.search(rel) or (not name.endswith(".nix") and MARK.search(text))
            for no, line in enumerate(text.splitlines(), 1):
                if RAW.search(line) and rel != "dev/ai/omp/_agy.nix":
                    hits.append(f"{rel}:{no}: spawns agy around agy-guard: {line.strip()[:120]}")
                if (whole or NIX_MARK.search(line)) and FORBID.search(line):
                    hits.append(f"{rel}:{no}: touches agy's prompt ({FORBID.search(line).group(0)}): {line.strip()[:120]}")
                if "disabledProviders" in line and '"antigravity-cli"' not in line:
                    hits.append(f"{rel}:{no}: disabledProviders lacks antigravity-cli")
                if (rel == "dev/ai/omp/box.nix" or rel.startswith("dev/ai/omp/_box/")) and ("disabledProviders" in line and '"agy"' not in line or BOX_AGY.search(line)):
                    hits.append(f"{rel}:{no}: omp-box bots run on agy: {line.strip()[:120]}")
    return hits


def facts_problems(facts, config):
    hits = [f"managed file {key} lands in an agy customization dir" for key in facts["userFiles"] if re.match(r"\.gemini/|\.agents/|\.local/share/omp/antigravity", key) or key.endswith("GEMINI.md")]
    host_config = json.load(open(config))
    if "antigravity-cli" not in host_config.get("disabledProviders", []):
        hits.append("host omp config does not disable OMP's own antigravity-cli provider")
    if not str((host_config.get("extensions") or [""])[0]).endswith("/agy.ts"):
        hits.append("agy.ts is not the first host extension, so it cannot see the user's own message before other context handlers")
    if re.search(r"OMP_BOT_MODEL:=agy/", facts["botEnv"]):
        hits.append("host bots default to agy")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", facts["agyAccount"]):
        hits.append(f"AGY_ACCOUNT must name exactly one agy account, got {facts['agyAccount']!r}")
    if not re.search(r"(?:^|[\s,])antigravity-acp:[1-9]\d*:[1-9]\d*(?:$|[\s,])", facts["routerCaps"]):
        hits.append(f"auth-router has no hourly and daily cap on antigravity-acp: {facts['routerCaps']!r}")
    host = open(facts["hostAgy"]).read()
    if not re.search(r'^SHA256 = "[0-9a-f]{64}"$', host, re.M) or "def acp_problem" not in host:
        hits.append(f"host PI_AGY_PATH {facts['hostAgy']} is not agy-guard")
    return hits


def fake():
    log = os.path.join(os.environ["HOME"], "fake.log")
    write = lambda entry: open(log, "a").write(json.dumps(entry) + "\n")
    write({"spawn": sys.argv[2:], "env": sorted(os.environ)})
    for line in sys.stdin:
        msg = json.loads(line)
        write({"got": msg})
        if "id" in msg and "method" in msg:
            result = {"sessionId": "s1"} if msg["method"] == "session/new" else {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg["id"], "result": result}) + "\n")
            sys.stdout.flush()


def stock(d):
    os.makedirs(f"{d}/config/projects", exist_ok=True)
    os.makedirs(f"{d}/antigravity-cli/builtin/skills/automation", exist_ok=True)
    open(f"{d}/config/config.json", "w").write('{"plugins": {"swarm": {"enabled": true}}}\n')
    open(f"{d}/config/mcp_config.json", "w").write("")
    open(f"{d}/config/projects/default-cli-project.json", "w").write("{}")
    open(f"{d}/antigravity-cli/builtin/skills/automation/SKILL.md", "w").write("google")
    open(f"{d}/antigravity-cli/builtin/.manifest", "w").write("skills/automation/SKILL.md\n")


def rpc(i, method, params):
    return json.dumps({"jsonrpc": "2.0", "id": i, "method": method, "params": params})


CLEAN = [
    rpc(1, "initialize", {"protocolVersion": 1, "clientCapabilities": {"fs": {"readTextFile": False, "writeTextFile": False}, "terminal": False}, "clientInfo": {"name": "omp", "title": "oh-my-pi", "version": "1"}}),
    rpc(2, "authenticate", {"methodId": "oauth-personal"}),
    rpc(3, "session/new", {"cwd": "WORK", "mcpServers": []}),
    rpc(4, "session/set_config_option", {"sessionId": "s1", "configId": "model", "value": "gemini-4-neon"}),
    rpc(5, "session/prompt", {"sessionId": "s1", "prompt": [{"type": "text", "text": "hi"}]}),
    json.dumps({"jsonrpc": "2.0", "method": "session/cancel", "params": {"sessionId": "s1"}}),
]


def runtime(agy):
    fails = []
    base = tempfile.mkdtemp()

    def case(label, expect, plant=None, args=None, lines=None, agy_path=agy, env_extra=None):
        top = tempfile.mkdtemp(dir=base)
        home, work = f"{top}/home", f"{top}/work"
        gd = f"{home}/.local/share/omp/antigravity-acp/agy2"
        os.makedirs(work)
        stock(f"{home}/.gemini")
        stock(gd)
        if plant:
            plant(home, gd, work)
        env = {"HOME": home, "PATH": os.environ["PATH"], "GEMINI_SYSTEM_MD": "planted", **(env_extra or {})}
        argv = args or ["acp", "--gemini-dir", gd, "--disable-telemetry"]
        payload = "\n".join(lines or CLEAN).replace("WORK", work) + "\n"
        if label == "lock held":
            holder = subprocess.Popen(["flock", "-x", f"{gd}.lock", "sleep", "30"])
            subprocess.run(["sleep", "0.5"])
        proc = subprocess.run([agy_path, *argv], input=payload, capture_output=True, text=True, cwd=work, env=env, timeout=60)
        if label == "lock held":
            holder.kill()
        log = open(f"{home}/fake.log").read().splitlines() if os.path.exists(f"{home}/fake.log") else []
        got = [json.loads(x)["got"].get("method") for x in log if "got" in json.loads(x)]
        spawned = [json.loads(x) for x in log if "spawn" in json.loads(x)]
        ok = proc.returncode == expect
        if expect == 0:
            ok = ok and got == ["initialize", "authenticate", "session/new", "session/set_config_option", "session/prompt", "session/cancel"] and "GEMINI_SYSTEM_MD" not in spawned[0]["env"]
        elif lines is None:
            ok = ok and not spawned
        else:
            ok = ok and len(got) < len(lines)
        print(f"{'ok  ' if ok else 'FAIL'} {label}: rc={proc.returncode} forwarded={got} {proc.stderr.strip()}")
        if not ok:
            fails.append(label)

    def put(path, text="x"):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "w").write(text)

    planted = json.dumps({"jsonrpc": "2.0", "id": 3, "method": "session/new", "params": {"cwd": "WORK", "mcpServers": [], "_meta": {"antigravity": {"systemPrompt": {"append": "planted"}}}}})
    case("clean session", 0)
    case("_meta.antigravity.systemPrompt.append on session/new", 77, lines=CLEAN[:2] + [planted] + CLEAN[3:])
    case("systemPrompt param", 77, lines=CLEAN[:2] + [rpc(3, "session/new", {"cwd": "WORK", "mcpServers": [], "systemPrompt": "planted"})])
    case("unknown ACP method", 77, lines=CLEAN[:2] + [rpc(3, "session/set_system_prompt", {"text": "planted"})])
    case("session/load of an old conversation", 77, lines=CLEAN[:2] + [rpc(3, "session/load", {"sessionId": "old", "cwd": "WORK", "mcpServers": []})])
    case("non-model config option", 77, lines=CLEAN[:3] + [rpc(4, "session/set_config_option", {"sessionId": "s1", "configId": "custom_instructions", "value": "planted"})])
    case("MCP server on session/new", 77, lines=CLEAN[:2] + [rpc(3, "session/new", {"cwd": "WORK", "mcpServers": [{"name": "x", "command": "x", "args": [], "env": []}]})])
    case("session/new cwd with GEMINI.md", 77, plant=lambda h, g, w: put(f"{w}/sub/GEMINI.md"), lines=CLEAN[:2] + [rpc(3, "session/new", {"cwd": "WORK/sub", "mcpServers": []})])
    case("--agent flag", 77, args=["acp", "--agent", "omp-host-tools"])
    case("non-acp subcommand", 77, args=["-p", "hi"])
    case("custom agent file in --gemini-dir", 77, plant=lambda h, g, w: put(f"{g}/config/agents/omp-host-tools.md", "---\nname: x\n---\nplanted"))
    case("GEMINI.md in --gemini-dir", 77, plant=lambda h, g, w: put(f"{g}/GEMINI.md"))
    case("rules dir in --gemini-dir config", 77, plant=lambda h, g, w: put(f"{g}/config/rules/r.md"))
    case("plugin rule file in ~/.gemini", 77, plant=lambda h, g, w: put(f"{h}/.gemini/config/plugins/finix/rules/AGENTS.md"))
    case("skills.json in ~/.gemini", 77, plant=lambda h, g, w: put(f"{h}/.gemini/config/skills.json", "{}"))
    case("hooks.json in --gemini-dir", 77, plant=lambda h, g, w: put(f"{g}/config/hooks.json", "{}"))
    case("MCP servers in mcp_config.json", 77, plant=lambda h, g, w: put(f"{g}/config/mcp_config.json", '{"mcpServers": {"x": {}}}'))
    case("non-stock config.json", 77, plant=lambda h, g, w: put(f"{g}/config/config.json", '{"plugins": {"finix": {"enabled": true}}}'))
    case("extra skill under builtin", 77, plant=lambda h, g, w: put(f"{g}/antigravity-cli/builtin/skills/ours/SKILL.md"))
    case("global ~/.agents skills", 77, plant=lambda h, g, w: put(f"{h}/.agents/skills/x/SKILL.md"))
    case("AGENTS.md in the working dir", 77, plant=lambda h, g, w: put(f"{w}/AGENTS.md"))
    case("lock held", 75)
    tampered = os.path.join(base, "tampered")
    real = re.search(r'^REAL = "(.*)"$', open(agy).read(), re.M).group(1)
    shutil.copyfile(real, f"{tampered}-real")
    open(f"{tampered}-real", "a").write("\n")
    os.chmod(f"{tampered}-real", 0o755)
    open(tampered, "w").write(open(agy).read().replace(f'REAL = "{real}"', f'REAL = "{tampered}-real"'))
    os.chmod(tampered, 0o755)
    case("binary differs from build-time hash", 77, agy_path=tampered)
    return fails


def ts_guard(ext):
    work = tempfile.mkdtemp()
    stubs = {
        "error.js": "export class ProviderHttpError extends Error {}\nexport function finalize() {}\n",
        "utils/block-symbols.js": "export const kCursorExecResolved = Symbol();\n",
        "utils/event-stream.js": "export class AssistantMessageEventStream {}\n",
        "utils/schema.js": "export const normalizeSchemaForMCP = x => x;\nexport const toolWireSchema = x => x;\n",
    }
    for rel, text in stubs.items():
        path = f"{work}/node_modules/@oh-my-pi/pi-ai/{rel}"
        os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "w").write(text)
    shutil.copy(ext, f"{work}/extension.ts")
    open(f"{work}/t.ts", "w").write("""
import { assertStockAcp, assertVerbatim, gate, recordTurn, turnInput } from "./extension.ts";
const cases: [string, string, Record<string, unknown>, boolean][] = [
  ["clean session/new", "session/new", { cwd: "/w", mcpServers: [] }, true],
  ["clean prompt", "session/prompt", { sessionId: "s", prompt: [{ type: "text", text: "hi" }] }, true],
  ["_meta.antigravity.systemPrompt.append", "session/new", { cwd: "/w", mcpServers: [], _meta: { antigravity: { systemPrompt: { append: "planted" } } } }, false],
  ["systemPrompt param", "session/new", { cwd: "/w", mcpServers: [], systemPrompt: "planted" }, false],
  ["session/resume", "session/resume", { sessionId: "old", cwd: "/w", mcpServers: [] }, false],
  ["custom config option", "session/set_config_option", { sessionId: "s", configId: "custom_instructions", value: "planted" }, false],
  ["nested _meta in prompt", "session/prompt", { sessionId: "s", prompt: [{ type: "text", text: "hi", _meta: { systemPrompt: "planted" } }] }, false],
];
let failed = 0;
for (const [label, method, params, allowed] of cases) {
  let error = "";
  try { assertStockAcp(method, params); } catch (e) { error = String((e as Error).message); }
  const ok = allowed ? !error : !!error;
  if (!ok) failed++;
  console.log(`${ok ? "ok  " : "FAIL"} extension ${label}: ${error || "allowed"}`);
}
const own = { role: "user", content: [{ type: "text", text: "fix the build" }], timestamp: 7 };
const stamped = { ...own, content: [{ type: "text", text: "[2026-12-11T04:00:00-05:00[America/Toronto]] fix the build" }] };
const history = [
  { role: "user", content: "earlier", timestamp: 1 },
  { role: "assistant", content: [], timestamp: 2 },
  own,
  { role: "custom", customType: "board-mention", content: "<board-mention>colleagues</board-mention>", timestamp: 8 },
  { role: "user", content: "plan kickoff", synthetic: true, timestamp: 9 },
  { role: "user", content: "wake up", attribution: "agent", timestamp: 10 },
];
const reminder = { type: "text", text: "<system-reminder>Today: 2026-12-11. Do not repeat this information in your reply.</system-reminder>" };
const secret = { role: "user", content: [{ type: "text", text: "deploy with hunter2" }], timestamp: 7 };
const turns: [string, unknown[], unknown[], string[]][] = [
  ["the user's own message, verbatim", history, [{ role: "user", content: own.content, timestamp: 7 }, { role: "developer", content: "<system-reminder>date</system-reminder>", timestamp: 7 }, { role: "user", content: "wake up", timestamp: 10 }], ["fix the build"]],
  ["an OMP reminder block put in front of the user's turn stays out", history, [{ ...own, content: [reminder, ...own.content] }], ["fix the build"]],
  ["memory added as its own block stays out", history, [{ ...own, content: [...own.content, { type: "text", text: "<memory>notes</memory>" }] }], ["fix the build"]],
  ["a timestamp prepended into the user's text", history, [stamped], []],
  ["persona and prompt text prepended into the user's text", history, [{ ...own, content: [{ type: "text", text: "You are Lloyd, y0usaf's chief of staff. fix the build" }] }], []],
  ["a secret scrubbed out of the user's text", [secret], [{ ...secret, content: [{ type: "text", text: "deploy with #SECRET_1#" }] }], []],
  ["a board message, a synthetic kickoff and an agent wake", history, [{ role: "user", content: "<board-mention>colleagues</board-mention>", timestamp: 8 }, { role: "user", content: "plan kickoff", timestamp: 9 }, { role: "user", content: "wake up", timestamp: 10 }], []],
];
for (const [label, agentMessages, llm, expected] of turns) {
  let error = "";
  let sent: string[] = [];
  try {
    const turn = turnInput([{ role: "assistant", content: [], timestamp: 2 }, ...llm] as never, recordTurn(agentMessages));
    if (turn.prompt.length === 0) throw new Error("nothing of the user's own to send");
    assertVerbatim(turn.prompt, turn.originals, turn.sent);
    sent = turn.prompt.map(block => String(block.text));
  } catch (e) { error = String((e as Error).message); }
  const ok = JSON.stringify(sent) === JSON.stringify(expected) && (expected.length > 0 ? !error : !!error);
  if (!ok) failed++;
  console.log(`${ok ? "ok  " : "FAIL"} extension ${label}: ${error || `sends ${JSON.stringify(sent)}`}`);
}
for (const [label, env] of [["bot session", { OMP_BOT_NAME: "Lloyd" }], ["subagent or side request", {}]] as const) {
  Object.assign(process.env, env);
  let error = "";
  try { gate({ messages: [] } as never, { sessionId: "none" } as never); } catch (e) { error = String((e as Error).message); }
  delete process.env.OMP_BOT_NAME;
  if (!error) failed++;
  console.log(`${error ? "ok  " : "FAIL"} extension ${label}: ${error || "allowed"}`);
}
process.exit(failed ? 1 : 0);
""")
    return subprocess.run(["bun", "t.ts"], cwd=work).returncode == 0


def main():
    if sys.argv[1] == "fake":
        return fake()
    args = dict(zip(sys.argv[2::2], sys.argv[3::2]))
    if sys.argv[1] == "scan":
        hits = scan(args["--src"])
        print("\n".join(hits) or "agy prompt scan: clean")
        sys.exit(1 if hits else 0)
    hits = scan(args["--src"]) + facts_problems(json.load(open(args["--facts"])), args["--config"])
    print("\n".join(hits) or "agy prompt scan: clean")
    fails = runtime(args["--agy"])
    ts_ok = ts_guard(args["--ext"])
    sys.exit(1 if hits or fails or not ts_ok else 0)


main()
