import * as fs from "node:fs";
import * as net from "node:net";
import * as path from "node:path";

const argv = process.argv.slice(2);
const flag = (name: string) => argv[argv.indexOf(name) + 1];
const login = path.basename(flag("--gemini-dir"));
const port = Number(flag("--ide-mcp-port"));
const log = (entry: Record<string, unknown>) => fs.appendFileSync(process.env.FAKE_AGY_LOG!, `${JSON.stringify({ login, ...entry })}\n`);
log({ ev: "spawn", argv, sshTty: process.env.SSH_TTY, gemini: process.env.GEMINI_API_KEY ?? null, autoUpdate: process.env.AGY_CLI_DISABLE_AUTO_UPDATE });
const send = (message: Record<string, unknown>) => process.stdout.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);
const update = (sessionId: string, body: Record<string, unknown>) => send({ method: "session/update", params: { sessionId, update: body } });
const options = [
	{ id: "model", type: "select", currentValue: "gemini-4-neon", options: [{ value: "gemini-4-neon" }] },
	{ id: "thought_level", type: "select", currentValue: "high", options: [{ value: "high" }] },
];

function mcp(): Promise<{ tools: string[]; result: string }> {
	return new Promise((resolve, reject) => {
		const socket = net.createConnection(port, "127.0.0.1");
		let buffer = "";
		let id = 0;
		const waiting = new Map<number, (value: any) => void>();
		const call = (method: string, params: Record<string, unknown>) =>
			new Promise<any>(done => {
				waiting.set(++id, done);
				socket.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
			});
		socket.setEncoding("utf8");
		socket.on("error", reject);
		socket.on("data", chunk => {
			buffer += chunk;
			for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
				const reply = JSON.parse(buffer.slice(0, end));
				buffer = buffer.slice(end + 1);
				waiting.get(reply.id)?.(reply.result ?? reply.error);
			}
		});
		socket.on("connect", async () => {
			await call("initialize", { protocolVersion: "2025-06-18" });
			const listed = await call("tools/list", {});
			const tools = listed.tools.map((tool: { name: string }) => tool.name);
			const result = await call("tools/call", { name: "probe_echo", arguments: { text: "ping" } });
			socket.end();
			resolve({ tools, result: result.content?.[0]?.text ?? JSON.stringify(result) });
		});
	});
}

async function handle(message: any): Promise<void> {
	const { id, method, params } = message;
	if (method === "initialize") return send({ id, result: { protocolVersion: 1, agentCapabilities: { loadSession: true } } });
	if (method === "authenticate") return send({ id, result: {} });
	if (method === "session/new") {
		log({ ev: "new", meta: params._meta ?? null });
		return send({ id, result: { sessionId: `fake-${login}`, configOptions: options } });
	}
	if (method === "session/set_config_option") return send({ id, result: { configOptions: options } });
	if (method === "session/prompt") {
		log({ ev: "prompt", prompt: params.prompt });
		if (login === "agy1") {
			update(params.sessionId, { sessionUpdate: "agent_message_chunk", content: { type: "text", text: "⚠ Individual quota reached (RESOURCE_EXHAUSTED). Resets in 1s." } });
			return send({ id, result: { stopReason: "end_turn" } });
		}
		const { tools, result } = await mcp();
		log({ ev: "mcp", tools, result });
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
		if (line) void handle(JSON.parse(line));
	}
});
