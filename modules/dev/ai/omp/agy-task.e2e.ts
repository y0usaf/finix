import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const dir = path.resolve(process.argv[2] ?? path.join(import.meta.dir, "agy-task"));
const { registerAgyTask, loadConfig } = await import(path.join(dir, "extension.ts"));
const root = fs.mkdtempSync(path.join(os.tmpdir(), "agy-task-e2e-"));
process.env.XDG_RUNTIME_DIR = path.join(root, "run");
const work = path.join(root, "work");
fs.mkdirSync(work, { recursive: true });
const agy = path.join(root, "agy");
fs.writeFileSync(agy, `#!/bin/sh\nexec ${JSON.stringify(process.execPath)} ${JSON.stringify(path.join(dir, "fake-agy.ts"))} "$@"\n`, { mode: 0o755 });

type Json = Record<string, any>;
let failures = 0;
let passed = 0;
function check(condition: unknown, label: string, detail?: unknown): void {
	if (condition) {
		passed++;
		return;
	}
	failures++;
	console.error(`FAIL ${label}${detail === undefined ? "" : `\n  ${typeof detail === "string" ? detail : JSON.stringify(detail)}`}`);
}

function tool(overrides: Json = {}) {
	const tools = new Map<string, Json>();
	const config = { binary: agy, geminiDir: path.join(root, "gemini", "acct"), account: "test@example.com", model: null, timeoutSec: 60, maxConcurrency: 2, permissions: "reject", ...overrides };
	registerAgyTask({ registerTool: (definition: Json) => tools.set(definition.name, definition), setLabel() {} }, config);
	const definition = tools.get("agy_task");
	if (!definition) throw new Error("agy_task was not registered");
	return { definition, config };
}

let logIndex = 0;
async function call(params: Json, options: { config?: Json; ctx?: Json; signal?: AbortSignal; abortAfterMs?: number } = {}) {
	const log = path.join(root, "log", String(++logIndex));
	fs.mkdirSync(log, { recursive: true });
	process.env.FAKE_AGY_LOG = log;
	const { definition, config } = tool(options.config);
	const updates: Json[] = [];
	const controller = new AbortController();
	if (options.abortAfterMs) setTimeout(() => controller.abort(), options.abortAfterMs);
	const started = Date.now();
	const result = await definition.execute("call-1", params, options.signal ?? controller.signal, (update: Json) => updates.push(update), { cwd: work, hasUI: false, ui: {}, ...options.ctx });
	const runs = fs.readdirSync(log).map(file => JSON.parse(fs.readFileSync(path.join(log, file), "utf8")) as Json);
	return { result, text: result.content.map((part: Json) => part.text).join("\n") as string, updates, runs, config, ms: Date.now() - started, pids: fs.readdirSync(log).map(file => Number(file.split(".")[0])) };
}

const alive = (pid: number) => {
	try {
		process.kill(pid, 0);
		return true;
	} catch {
		return false;
	}
};
const methods = (run: Json) => (run.calls as Json[]).map(entry => entry.method);

{
	const { result, text, updates, runs, config } = await call({ prompt: "scenario:stream fix the tests", model: "gemini-4-carbon" });
	check(!result.isError, "stream: succeeds", text);
	check(text.startsWith("Fixed the failing test. All tests pass now."), "stream: returns Google's final message", text);
	check(text.includes("Files changed (1): /work/src/app.ts"), "stream: lists changed files", text);
	check(!text.includes("README.md"), "stream: reads are not changes", text);
	check(text.includes("Commands run (1):\n- ✓ npm test"), "stream: lists commands", text);
	check(updates.length >= 3, "stream: streams progress", updates.length);
	const seen = updates.map(update => update.content[0].text).join("\n");
	check(seen.includes("Plan:") && seen.includes("[~] Run tests"), "stream: progress shows the plan", seen);
	check(seen.includes("execute: Run npm test — npm test"), "stream: progress shows tool calls", seen);
	check(seen.includes("Thinking:") || seen.includes("All tests pass"), "stream: progress shows thought or text", seen);
	check(runs.length === 1, "stream: one agy process", runs.length);
	const run = runs[0]!;
	check(JSON.stringify(run.argv) === JSON.stringify(["acp", "--gemini-dir", config.geminiDir]), "stream: argv is exactly acp --gemini-dir <account dir>", run.argv);
	check(!run.argv.includes("--agent") && !run.argv.some((arg: string) => arg.startsWith("--agent")), "stream: argv never has --agent", run.argv);
	check(!run.argv.includes("--dangerously-skip-permissions"), "stream: argv never skips permissions", run.argv);
	check(run.sshTty === "omp-agy-file-auth" && run.cwd === work, "stream: file-backed auth marker and cwd", run);
	check(JSON.stringify(methods(run)) === JSON.stringify(["initialize", "session/new", "session/set_config_option", "session/prompt"]), "stream: ACP call sequence", methods(run));
	const newSession = run.calls[1].params;
	check(newSession.cwd === work && Array.isArray(newSession.mcpServers) && newSession.mcpServers.length === 0 && newSession._meta === undefined, "stream: no MCP servers or meta injected", newSession);
	check(run.calls[2].params.configId === "model" && run.calls[2].params.value === "gemini-4-carbon", "stream: model selected via config option", run.calls[2].params);
	const sent = run.calls[3].params;
	check(sent.prompt.length === 1 && sent.prompt[0].text === "scenario:stream fix the tests" && sent._meta === undefined, "stream: the prompt is the task alone", sent);
	check(result.details.model === "gemini-4-carbon" && result.details.toolCalls === 3, "stream: details", result.details);
}

{
	const plain = await call({ prompt: "scenario:slow" });
	check(!methods(plain.runs[0]!).includes("session/set_config_option") && plain.result.details.model === "gemini-4-neon", "model: unset keeps agy's default", methods(plain.runs[0]!));
	const suffixed = await call({ prompt: "scenario:slow", model: "claude-opus-5-5" });
	check(suffixed.result.details.model === "claude-opus-5-5-high", "model: picks the advertised effort suffix", suffixed.result.details);
	const missing = await call({ prompt: "scenario:slow", model: "gpt-9" });
	check(missing.result.isError && missing.text.includes("offers no model gpt-9"), "model: unknown model is an error", missing.text);
}

{
	const rejected = await call({ prompt: "scenario:permission" }, { config: { permissions: "reject" } });
	check(rejected.text.includes("permission outcome: reject-once") && rejected.text.includes("Permissions refused (1): rm -rf build"), "permission: reject mode rejects", rejected.text);
	const allowed = await call({ prompt: "scenario:permission" }, { config: { permissions: "allow" } });
	check(allowed.text.includes("permission outcome: allow-once") && !allowed.text.includes("Permissions refused"), "permission: allow mode allows once (never always)", allowed.text);
	const prompts: Json[] = [];
	const approved = await call({ prompt: "scenario:permission" }, { config: { permissions: "ask" }, ctx: { hasUI: true, ui: { approve: async (prompt: Json) => (prompts.push(prompt), "once") } } });
	check(approved.text.includes("permission outcome: allow-once") && prompts.length === 1 && prompts[0]!.full.includes("rm -rf build"), "permission: ask mode uses omp's approval prompt", { text: approved.text, prompts });
	const denied = await call({ prompt: "scenario:permission" }, { config: { permissions: "ask" }, ctx: { hasUI: true, ui: { approve: async () => "deny" } } });
	check(denied.text.includes("permission outcome: reject-once"), "permission: ask mode honours deny", denied.text);
	const headless = await call({ prompt: "scenario:permission" }, { config: { permissions: "ask" }, ctx: { hasUI: false, ui: { approve: async () => "once" } } });
	check(headless.text.includes("permission outcome: reject-once"), "permission: ask without a UI rejects", headless.text);
	const viaTool = await call({ prompt: "scenario:permission" }, { config: { permissions: "ask" }, ctx: { hasUI: false, toolContext: { hasUI: true, ui: { approve: async () => "session" } } } });
	check(viaTool.text.includes("permission outcome: allow-once"), "permission: ask prefers the tool call's UI", viaTool.text);
	const answered = await call({ prompt: "scenario:question" }, { config: { permissions: "ask" }, ctx: { hasUI: true, ui: { select: async () => "dev" } } });
	check(answered.text.includes("question outcome: dev"), "permission: agent questions reach the user", answered.text);
	const unanswered = await call({ prompt: "scenario:question" }, { config: { permissions: "allow" } });
	check(unanswered.text.includes("question outcome: cancelled"), "permission: questions are never auto-answered", unanswered.text);
}

{
	const { result, text, runs, pids } = await call({ prompt: "scenario:hang" }, { abortAfterMs: 600 });
	check(result.isError && result.details.error === "aborted" && text.includes("aborted by omp"), "cancel: abort ends the task", text);
	check(methods(runs[0]!).includes("session/cancel") && runs[0]!.events.some((entry: Json) => entry.name === "cancelled"), "cancel: session/cancel reached the agent", runs[0]);
	check(text.includes("Working on it"), "cancel: partial progress is returned", text);
	check(pids.every(pid => !alive(pid)), "cancel: agy exited", pids);
	const stubborn = await call({ prompt: "scenario:stubborn" }, { abortAfterMs: 300 });
	check(stubborn.result.isError && stubborn.pids.every(pid => !alive(pid)), "cancel: an agent ignoring cancel and SIGTERM is killed", stubborn.text);
	check(stubborn.ms < 12_000, "cancel: kill is bounded", stubborn.ms);
	const timed = await call({ prompt: "scenario:hang", timeout: 1 });
	check(timed.result.isError && timed.result.details.error === "timeout" && timed.text.includes("timed out after 1s"), "cancel: timeout cancels", timed.text);
	check(methods(timed.runs[0]!).includes("session/cancel"), "cancel: timeout sends session/cancel", methods(timed.runs[0]!));
	const early = new AbortController();
	early.abort();
	const before = await call({ prompt: "scenario:stream" }, { signal: early.signal });
	check(before.result.isError && before.runs.length === 0, "cancel: an aborted call never starts agy", before.runs.length);
}

{
	const quota = await call({ prompt: "scenario:quota" });
	check(quota.result.isError && quota.result.details.error === "quota", "quota: 429 is reported", quota.text);
	check(quota.text.includes("quota exhausted (429)") && quota.text.includes("test@example.com") && quota.text.includes("No retry"), "quota: message names account and no retry", quota.text);
	check(quota.runs.length === 1 && methods(quota.runs[0]!).filter(method => method === "session/prompt").length === 1, "quota: exactly one attempt", quota.runs.map(methods));
	check(methods(quota.runs[0]!).includes("session/cancel") && quota.ms < 8_000, "quota: agy's own retries are cancelled", { ms: quota.ms });
	const forbidden = await call({ prompt: "scenario:forbidden" });
	check(forbidden.result.isError && forbidden.result.details.error === "restricted" && forbidden.text.includes("restricted (403)"), "quota: 403 is reported as a restriction", forbidden.text);
	check(forbidden.runs.length === 1, "quota: 403 is not retried", forbidden.runs.length);
	const crash = await call({ prompt: "scenario:crash" });
	check(crash.result.isError && crash.text.includes("code 3") && crash.text.includes("something broke"), "crash: exit code and stderr are reported", crash.text);
}

{
	const log = path.join(root, "log", "concurrency");
	fs.mkdirSync(log, { recursive: true });
	process.env.FAKE_AGY_LOG = log;
	const first = tool({ maxConcurrency: 2 }).definition;
	const second = tool({ maxConcurrency: 2 }).definition;
	const waits: string[] = [];
	const results = await Promise.all(
		Array.from({ length: 5 }, (_, index) =>
			(index % 2 ? first : second).execute(`c${index}`, { prompt: "scenario:slow" }, new AbortController().signal, (update: Json) => waits.push(update.content[0].text), { cwd: work, hasUI: false, ui: {} }),
		),
	);
	check(results.every((result: Json) => !result.isError && result.content[0].text.startsWith("slow done")), "concurrency: every task completes", results.map((result: Json) => result.content[0].text));
	const spans = fs.readdirSync(log).map(file => JSON.parse(fs.readFileSync(path.join(log, file), "utf8")) as Json);
	const marks = spans.flatMap(run => run.events.filter((entry: Json) => entry.name.startsWith("prompt-")).map((entry: Json) => ({ at: entry.at, delta: entry.name === "prompt-start" ? 1 : -1 })));
	marks.sort((a, b) => a.at - b.at || a.delta - b.delta);
	let running = 0;
	let peak = 0;
	for (const mark of marks) peak = Math.max(peak, (running += mark.delta));
	check(spans.length === 5 && peak === 2, "concurrency: at most 2 agents ran at once, and 2 did", { spans: spans.length, peak });
	check(waits.some(text => text.includes("Waiting for one of 2 Antigravity slots")), "concurrency: waiting is shown", waits.slice(0, 3));
	check(fs.readdirSync(path.join(process.env.XDG_RUNTIME_DIR!, "omp-agy-task")).every(sub => fs.readdirSync(path.join(process.env.XDG_RUNTIME_DIR!, "omp-agy-task", sub)).length === 0), "concurrency: slots are released", null);
	const slotDir = path.join(process.env.XDG_RUNTIME_DIR!, "omp-agy-task", fs.readdirSync(path.join(process.env.XDG_RUNTIME_DIR!, "omp-agy-task"))[0]!);
	fs.writeFileSync(path.join(slotDir, "slot-0"), "2147483646 dead-owner");
	fs.writeFileSync(path.join(slotDir, "slot-1"), "2147483646 dead-owner");
	const reclaimed = await call({ prompt: "scenario:slow" });
	check(!reclaimed.result.isError, "concurrency: slots of dead owners are reclaimed", reclaimed.text);
}

{
	fs.writeFileSync(path.join(work, "notes.txt"), "remember the milk");
	fs.writeFileSync(path.join(work, "pixel.png"), Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==", "base64"));
	const { text } = await call({ prompt: "scenario:echo", attachments: ["notes.txt", path.join(work, "pixel.png")] });
	const blocks = JSON.parse(text.split("\n")[0]!) as Json[];
	check(blocks.length === 3 && blocks[1]!.type === "resource" && blocks[1]!.resource.text === "remember the milk" && blocks[2]!.type === "image" && blocks[2]!.mimeType === "image/png", "attachments: text embedded, image attached", blocks);
	const missing = await call({ prompt: "scenario:echo", attachments: ["nope.txt"] });
	check(missing.result.isError && missing.runs.every(run => !methods(run).includes("session/prompt")), "attachments: a missing file fails before prompting", missing.text);
}

{
	const file = path.join(root, "config.json");
	fs.writeFileSync(file, JSON.stringify({ binary: "/nonexistent/agy", geminiDir: "~/acct", account: "a@b.c", model: "gemini-4-neon", timeoutSec: 90, maxConcurrency: 3, permissions: "allow" }));
	process.env.AGY_TASK_BIN = agy;
	const loaded = loadConfig(file);
	delete process.env.AGY_TASK_BIN;
	check(loaded.binary === agy && loaded.geminiDir === path.join(os.homedir(), "acct") && loaded.maxConcurrency === 3 && loaded.permissions === "allow", "config: loads, expands ~, honours AGY_TASK_BIN", loaded);
	fs.writeFileSync(file, JSON.stringify({ binary: agy, geminiDir: "/x", permissions: "yolo" }));
	let threw = false;
	try {
		loadConfig(file);
	} catch {
		threw = true;
	}
	check(threw, "config: rejects an unknown permission mode", null);
}

fs.rmSync(root, { recursive: true, force: true });
console.log(`agy-task-e2e: ${passed} passed, ${failures} failed`);
process.exit(failures ? 1 : 0);
