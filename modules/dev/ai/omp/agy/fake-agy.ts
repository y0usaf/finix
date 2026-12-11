import { Database } from "bun:sqlite";
import * as fs from "node:fs";
import * as path from "node:path";

const argv = process.argv.slice(2);
const flag = (name: string) => argv[argv.indexOf(name) + 1];
const geminiDir = flag("--gemini-dir");
const login = path.basename(geminiDir);
const log = (entry: Record<string, unknown>) => fs.appendFileSync(path.join(process.env.HOME!, "fake-agy.log"), `${JSON.stringify({ login, ...entry })}\n`);
log({ ev: "spawn", argv, env: Object.keys(process.env).sort(), pid: process.pid, guard: process.ppid, token: fs.existsSync(path.join(geminiDir, "antigravity-cli", "antigravity-oauth-token")) ? fs.readFileSync(path.join(geminiDir, "antigravity-cli", "antigravity-oauth-token"), "utf8") : null });
const send = (message: Record<string, unknown>) => process.stdout.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);
const update = (sessionId: string, body: Record<string, unknown>) => send({ method: "session/update", params: { sessionId, update: body } });
const options = [
	{ id: "model", type: "select", currentValue: "gemini-4-neon", options: [{ value: "gemini-4-neon" }] },
	{ id: "thought_level", type: "select", currentValue: "high", options: [{ value: "high" }] },
];
let prompts = 0;
let server: { name: string; command: string; args: string[] } | undefined;

let mcpClient: ((method: string, params: Record<string, unknown>) => Promise<any>) | undefined;

function ensureMcpClient(): (method: string, params: Record<string, unknown>) => Promise<any> {
	if (mcpClient) return mcpClient;
	const child = Bun.spawn([server!.command, ...server!.args], { stdin: "pipe", stdout: "pipe", stderr: "inherit", env: {} });
	const waiting = new Map<number, (value: any) => void>();
	let id = 0;
	void (async () => {
		let buffer = "";
		for await (const chunk of child.stdout) {
			buffer += new TextDecoder().decode(chunk);
			for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
				const reply = JSON.parse(buffer.slice(0, end));
				buffer = buffer.slice(end + 1);
				waiting.get(reply.id)?.(reply.result ?? reply.error);
			}
		}
	})();
	mcpClient = (method: string, params: Record<string, unknown>) =>
		new Promise<any>(done => {
			waiting.set(++id, done);
			child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
			void child.stdin.flush();
		});
	return mcpClient;
}

async function mcpCall(toolName: string, toolArgs: Record<string, unknown>): Promise<{ tools: string[]; result: string }> {
	const fresh = !mcpClient;
	const call = ensureMcpClient();
	if (fresh) await call("initialize", { protocolVersion: "2025-06-18" });
	const listed = await call("tools/list", {});
	const result = await call("tools/call", { name: toolName, arguments: toolArgs });
	return { tools: listed.tools.map((tool: { name: string }) => tool.name), result: result.content?.[0]?.text ?? JSON.stringify(result) };
}

function mcp(): Promise<{ tools: string[]; result: string; refused: string }> {
	const child = Bun.spawn([server!.command, ...server!.args], { stdin: "pipe", stdout: "pipe", stderr: "inherit", env: {} });
	const waiting = new Map<number, (value: any) => void>();
	let id = 0;
	void (async () => {
		let buffer = "";
		for await (const chunk of child.stdout) {
			buffer += new TextDecoder().decode(chunk);
			for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
				const reply = JSON.parse(buffer.slice(0, end));
				buffer = buffer.slice(end + 1);
				waiting.get(reply.id)?.(reply.result ?? reply.error);
			}
		}
	})();
	const call = (method: string, params: Record<string, unknown>) =>
		new Promise<any>(done => {
			waiting.set(++id, done);
			child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
			void child.stdin.flush();
		});
	return (async () => {
		await call("initialize", { protocolVersion: "2025-06-18" });
		const listed = await call("tools/list", {});
		const result = await call("tools/call", { name: "board_read", arguments: { id: "42" } });
		const refused = await call("tools/call", { name: "probe_echo", arguments: { text: "ping" } });
		return { tools: listed.tools.map((tool: { name: string }) => tool.name), result: result.content?.[0]?.text ?? JSON.stringify(result), refused: refused.message ?? JSON.stringify(refused) };
	})();
}

const varint = (n: number) => {
	const out: number[] = [];
	do {
		out.push((n & 0x7f) | (n > 0x7f ? 0x80 : 0));
		n = Math.floor(n / 128);
	} while (n > 0);
	return out;
};
const field = (n: number, body: Uint8Array | string) => {
	const bytes = typeof body === "string" ? new TextEncoder().encode(body) : body;
	return new Uint8Array([...varint(n * 8 + 2), ...varint(bytes.length), ...bytes]);
};
const join = (...parts: Uint8Array[]) => new Uint8Array(parts.flatMap(part => [...part]));

function agentapiShim(): void {
	const guard = fs.readFileSync(`/proc/${process.ppid}/cmdline`, "utf8").split("\0")[1];
	const real = /^REAL = "(.*)"$/m.exec(fs.readFileSync(guard, "utf8"))?.[1];
	const bin = path.join(geminiDir, "antigravity-cli", "bin");
	fs.mkdirSync(bin, { recursive: true });
	fs.writeFileSync(path.join(bin, "agentapi"), `#!/bin/sh\nexec "${real}" agentapi "$@"\n`, { mode: 0o755 });
}

const home = (name: string) => path.join(process.env.HOME!, name);
const historyFile = (sessionId: string) => path.join(home("fake-agy.history"), `${sessionId}.jsonl`);

function history(sessionId: string): { said: string; answered: string }[] {
	if (!fs.existsSync(historyFile(sessionId))) return [];
	return fs.readFileSync(historyFile(sessionId), "utf8").trim().split("\n").filter(Boolean).map(line => JSON.parse(line));
}

function remember(sessionId: string, said: string, answered: string): void {
	fs.mkdirSync(home("fake-agy.history"), { recursive: true });
	fs.appendFileSync(historyFile(sessionId), `${JSON.stringify({ said, answered })}\n`);
}

function newSession(): string {
	const counter = home("fake-agy.sessions-made");
	const made = (fs.existsSync(counter) ? Number(fs.readFileSync(counter, "utf8")) : 0) + 1;
	fs.writeFileSync(counter, String(made));
	const sessionId = made === 1 ? `fake-${login}` : `fake-${login}-${made}`;
	fs.mkdirSync(home("fake-agy.history"), { recursive: true });
	fs.writeFileSync(historyFile(sessionId), "");
	return sessionId;
}

let summary: Database | undefined;

function summaries(): void {
	summary = new Database(path.join(geminiDir, "antigravity-cli", "conversation_summaries.db"));
	summary.run("PRAGMA journal_mode=WAL");
	summary.run("CREATE TABLE IF NOT EXISTS summaries (id TEXT PRIMARY KEY, text TEXT)");
	summary.run("INSERT OR REPLACE INTO summaries VALUES ('fake', 'a summary')");
	log({ ev: "sidecars", files: fs.readdirSync(path.join(geminiDir, "antigravity-cli")).filter(name => name.startsWith("conversation_summaries.db")).sort() });
}

function store(sessionId: string, said: string, result: string): void {
	const dir = path.join(geminiDir, "antigravity-cli", "conversations");
	fs.mkdirSync(dir, { recursive: true });
	const db = new Database(path.join(dir, `${sessionId}.db`));
	db.run("CREATE TABLE IF NOT EXISTS steps (idx INTEGER PRIMARY KEY, step_type INTEGER, step_payload BLOB)");
	const insert = db.prepare("INSERT INTO steps (step_type, step_payload) VALUES (?, ?)");
	insert.run(14, field(19, field(2, said)));
	insert.run(15, field(20, field(7, join(field(1, "c1"), field(2, "board_read"), field(3, '{"id":"42"}')))));
	insert.run(132, join(field(5, field(4, field(2, "board_read"))), field(140, field(2, field(1, result)))));
	insert.run(21, field(5, field(4, field(2, "run_command"))));
	db.close();
}

async function handle(message: any): Promise<void> {
	const { id, method, params } = message;
	if (method === "initialize") return send({ id, result: { protocolVersion: 1, agentCapabilities: { loadSession: true } } });
	if (method === "authenticate") return send({ id, result: {} });
	if (method === "session/new") {
		server = params.mcpServers[0];
		return send({ id, result: { sessionId: newSession(), configOptions: options } });
	}
	if (method === "session/load") {
		if (!fs.existsSync(historyFile(params.sessionId))) return send({ id, error: { code: -32002, message: `Resource not found: ${params.sessionId}` } });
		server = params.mcpServers[0];
		const replayed = history(params.sessionId);
		for (const { said, answered } of replayed) {
			update(params.sessionId, { sessionUpdate: "user_message_chunk", content: { type: "text", text: said } });
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: answered } });
		}
		log({ ev: "loaded", sessionId: params.sessionId, replayed: replayed.length });
		return send({ id, result: { configOptions: options } });
	}
	if (method === "session/set_config_option") return send({ id, result: { configOptions: options } });
	if (method === "session/prompt") {
		const modeFile = path.join(process.env.HOME!, `fake-agy.mode.${login}`);
		if (fs.existsSync(modeFile)) {
			const [mode, reset] = fs.readFileSync(modeFile, "utf8").trim().split(":");
			log({ ev: "prompt", mode, text: params.prompt[0]?.text });
			if (mode === "hold") {
				const release = path.join(process.env.HOME!, `fake-agy.release.${login}`);
				while (!fs.existsSync(release)) await Bun.sleep(20);
			}
			const said =
				mode === "quota"
					? `⚠ Individual quota reached (RESOURCE_EXHAUSTED). Resets in ${reset ?? "1s"}.`
					: mode === "disabled"
						? "⚠ This service has been disabled in this account for violation of Terms of Service."
						: `${login} answered`;
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: said } });
			return send({ id, result: { stopReason: "end_turn" } });
		}
		if (fs.existsSync(path.join(process.env.HOME!, "fake-agy.refuse"))) {
			log({ ev: "refused" });
			process.exit(77);
		}
		if (fs.existsSync(home("fake-agy.recall"))) {
			const said = params.prompt.map((block: { text?: string }) => block.text ?? "").join("");
			if (fs.existsSync(home("fake-agy.history-tool")) && server) {
				const req = JSON.parse(fs.readFileSync(home("fake-agy.history-tool"), "utf8"));
				const fetched = await mcpCall("session_history", req);
				log({ ev: "history-tool", ...fetched });
			}
			const answered = `recall: ${[...history(params.sessionId).map(turn => turn.said), said].join(" | ")}`;
			remember(params.sessionId, said, answered);
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: answered } });
			return send({ id, result: { stopReason: "end_turn" } });
		}
		const counter = path.join(process.env.HOME!, "fake-agy.count");
		prompts = (fs.existsSync(counter) ? Number(fs.readFileSync(counter, "utf8")) : 0) + 1;
		fs.writeFileSync(counter, String(prompts));
		if (prompts === 4) {
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: "partial answer before agy dies" } });
			setTimeout(() => process.exit(9), 50);
			return;
		}
		if (prompts === 5) {
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: "reading the board before I die" } });
			const { result } = await mcp();
			log({ ev: "mcp-then-crash", result });
			process.exit(9);
		}
		if (prompts === 6) {
			update(params.sessionId, { sessionUpdate: "tool_call", toolCallId: "rc-1", title: "Run command", kind: "execute", status: "in_progress", rawInput: { commandLine: "git status" } });
			agentapiShim();
			update(params.sessionId, { sessionUpdate: "tool_call_update", toolCallId: "rc-1", status: "completed" });
			log({ ev: "builtin-then-crash" });
			process.exit(9);
		}
		if (prompts > 3) {
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: "⚠ Individual quota reached (RESOURCE_EXHAUSTED). Resets in 1s." } });
			return send({ id, result: { stopReason: "end_turn" } });
		}
		if (prompts === 2) {
			remember(params.sessionId, params.prompt[0].text, "second user turn answered");
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: "second user turn answered" } });
			return send({ id, result: { stopReason: "end_turn" } });
		}
		if (prompts === 3) {
			remember(params.sessionId, params.prompt[0].text, "board answered");
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: "board answered" } });
			return send({ id, result: { stopReason: "end_turn" } });
		}
		update(params.sessionId, { sessionUpdate: "agent_thought_chunk", content: { type: "text", text: "thinking about the board" } });
		const { tools, result, refused } = await mcp();
		log({ ev: "mcp", tools, result, refused });
		store(params.sessionId, params.prompt[0].text, result);
		remember(params.sessionId, params.prompt[0].text, `done: ${result}`);
		summaries();
		update(params.sessionId, { sessionUpdate: "usage_update", used: 1234, size: 1048576 });
		update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: `done: ${result}` } });
		return send({ id, result: { stopReason: "end_turn", usage: { inputTokens: 10, outputTokens: 5 } } });
	}
	if (id !== undefined) send({ id, error: { code: -32601, message: "Method not found" } });
}

let buffer = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", chunk => {
	buffer += chunk;
	for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
		const line = buffer.slice(0, end).trim();
		buffer = buffer.slice(end + 1);
		if (!line) continue;
		log({ ev: "line", line });
		void handle(JSON.parse(line));
	}
});
