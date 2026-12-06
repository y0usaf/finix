import * as fs from "node:fs";
import * as path from "node:path";

type Json = Record<string, any>;

const logDir = process.env.FAKE_AGY_LOG;
const record: Json = { argv: process.argv.slice(2), sshTty: process.env.SSH_TTY, cwd: process.cwd(), calls: [] as Json[], events: [] as Json[] };
const save = () => {
	if (logDir) fs.writeFileSync(path.join(logDir, `${process.pid}.json`), JSON.stringify(record));
};
const event = (name: string, extra: Json = {}) => {
	record.events.push({ name, at: Date.now(), ...extra });
	save();
};
save();

let nextId = 1000;
const waiting = new Map<number, (message: Json) => void>();
const cancels = new Map<string, () => void>();
const send = (message: Json) => process.stdout.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);
const notify = (sessionId: string, update: Json) => send({ method: "session/update", params: { sessionId, update } });
const ask = (method: string, params: Json) =>
	new Promise<Json>(resolve => {
		const id = ++nextId;
		waiting.set(id, resolve);
		send({ id, method, params });
	});
const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));
const text = (sessionId: string, value: string, kind = "agent_message_chunk") => notify(sessionId, { sessionUpdate: kind, content: { type: "text", text: value } });
const OPTIONS = [
	{ optionId: "allow-once", name: "Allow", kind: "allow_once" },
	{ optionId: "allow-always", name: "Allow always", kind: "allow_always" },
	{ optionId: "reject-once", name: "Deny", kind: "reject_once" },
];
const CONFIG = [
	{
		id: "model",
		name: "Model",
		type: "select",
		currentValue: "gemini-4-neon",
		options: [{ value: "gemini-4-neon" }, { value: "gemini-4-carbon" }, { value: "claude-opus-5-5-high" }],
	},
];

async function prompt(params: Json): Promise<Json> {
	const sessionId = params.sessionId as string;
	const first = (params.prompt as Json[]).find(block => block.type === "text")?.text ?? "";
	const scenario = /scenario:(\w+)/.exec(first)?.[1] ?? "stream";
	const cancelled = new Promise<void>(resolve => cancels.set(sessionId, resolve));
	event("prompt-start", { scenario });
	try {
		switch (scenario) {
			case "stream": {
				text(sessionId, "Reading the repository first.", "agent_thought_chunk");
				notify(sessionId, { sessionUpdate: "plan", entries: [{ content: "Run tests", status: "in_progress", priority: "high" }, { content: "Fix app", status: "pending", priority: "high" }] });
				notify(sessionId, { sessionUpdate: "tool_call", toolCallId: "t1", title: "Run npm test", kind: "execute", status: "in_progress", rawInput: { command: "npm test" } });
				await sleep(300);
				notify(sessionId, { sessionUpdate: "tool_call_update", toolCallId: "t1", status: "completed", content: [{ type: "content", content: { type: "text", text: "1 failing" } }] });
				notify(sessionId, { sessionUpdate: "tool_call", toolCallId: "t2", title: "Edit src/app.ts", kind: "edit", status: "pending", locations: [{ path: "/work/src/app.ts" }] });
				notify(sessionId, { sessionUpdate: "tool_call_update", toolCallId: "t2", status: "completed", content: [{ type: "diff", path: "/work/src/app.ts", oldText: "a", newText: "b" }] });
				notify(sessionId, { sessionUpdate: "tool_call", toolCallId: "t3", title: "Read README.md", kind: "read", status: "completed", locations: [{ path: "/work/README.md" }] });
				notify(sessionId, { sessionUpdate: "plan", entries: [{ content: "Run tests", status: "completed", priority: "high" }, { content: "Fix app", status: "completed", priority: "high" }] });
				await sleep(300);
				text(sessionId, "Fixed the failing test. ");
				text(sessionId, "All tests pass now.");
				return { stopReason: "end_turn" };
			}
			case "permission": {
				notify(sessionId, { sessionUpdate: "tool_call", toolCallId: "p1", title: "rm -rf build", kind: "execute", status: "pending", rawInput: { command: "rm -rf build" } });
				const answer = await ask("session/request_permission", { sessionId, toolCall: { toolCallId: "p1", title: "rm -rf build", kind: "execute", rawInput: { command: "rm -rf build" } }, options: OPTIONS });
				const outcome = answer.result?.outcome;
				const chosen = outcome?.outcome === "selected" ? outcome.optionId : "cancelled";
				event("permission", { chosen });
				notify(sessionId, { sessionUpdate: "tool_call_update", toolCallId: "p1", status: chosen === "allow-once" ? "completed" : "failed" });
				text(sessionId, `permission outcome: ${chosen}`);
				return { stopReason: "end_turn" };
			}
			case "question": {
				const answer = await ask("session/request_permission", { sessionId, toolCall: { toolCallId: "interaction_1", title: "Which branch?" }, options: [{ optionId: "main", name: "main", kind: "allow_once" }, { optionId: "dev", name: "dev", kind: "allow_once" }] });
				const outcome = answer.result?.outcome;
				text(sessionId, `question outcome: ${outcome?.outcome === "selected" ? outcome.optionId : "cancelled"}`);
				return { stopReason: "end_turn" };
			}
			case "hang": {
				text(sessionId, "Working on it…");
				await cancelled;
				event("cancelled");
				return { stopReason: "cancelled" };
			}
			case "stubborn": {
				process.on("SIGTERM", () => event("sigterm-ignored"));
				text(sessionId, "Never stopping.");
				await new Promise(() => undefined);
				return { stopReason: "end_turn" };
			}
			case "quota": {
				text(sessionId, "Let me look.\n⚠ API error (attempt 1): RESOURCE_EXHAUSTED (code 429): Individual quota reached. Resets in 124h.\n");
				await Promise.race([cancelled, sleep(10_000)]);
				event("cancelled");
				return { stopReason: "cancelled" };
			}
			case "forbidden":
				throw Object.assign(new Error("PERMISSION_DENIED (code 403): The caller does not have permission"), { code: -32603 });
			case "slow": {
				await sleep(400);
				text(sessionId, "slow done");
				return { stopReason: "end_turn" };
			}
			case "echo": {
				text(sessionId, JSON.stringify(params.prompt));
				return { stopReason: "end_turn" };
			}
			case "crash": {
				process.stderr.write("fatal: something broke\n");
				process.exit(3);
			}
		}
		throw new Error(`unknown scenario ${scenario}`);
	} finally {
		event("prompt-end", { scenario });
	}
}

async function handle(message: Json): Promise<unknown> {
	record.calls.push({ method: message.method, params: message.params });
	save();
	const params = message.params ?? {};
	switch (message.method) {
		case "initialize":
			return { protocolVersion: 1, agentCapabilities: { loadSession: true, promptCapabilities: { image: true, embeddedContext: true } }, agentInfo: { name: "agy", version: "fake" } };
		case "session/new":
			return { sessionId: `session-${process.pid}`, configOptions: CONFIG };
		case "session/set_config_option":
			return { configOptions: CONFIG.map(option => ({ ...option, currentValue: params.value })) };
		case "session/prompt":
			return prompt(params);
		case "session/cancel":
			cancels.get(params.sessionId)?.();
			return undefined;
	}
	throw Object.assign(new Error(`Method not found: ${message.method}`), { code: -32601 });
}

let buffer = "";
const decoder = new TextDecoder();
for await (const chunk of Bun.stdin.stream()) {
	buffer += decoder.decode(chunk, { stream: true });
	for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
		const line = buffer.slice(0, end).trim();
		buffer = buffer.slice(end + 1);
		if (!line) continue;
		const message = JSON.parse(line) as Json;
		if (message.method === undefined) {
			waiting.get(message.id)?.(message);
			waiting.delete(message.id);
			continue;
		}
		handle(message).then(
			result => message.id !== undefined && send({ id: message.id, result: result ?? null }),
			error => message.id !== undefined && send({ id: message.id, error: { code: error.code ?? -32603, message: error.message } }),
		);
	}
}
