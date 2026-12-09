import { randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";
import { createConnection } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";
import * as readline from "node:readline";
import optchat from "./optchat/extension.ts";
import { readView, STORE } from "./optchat/store.ts";

const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
const TIMEOUT_MS = 10_000;
const RESPONSE_MAX = 8 * 1024 * 1024;

interface McpTool {
	name: string;
	description: string;
	inputSchema: Record<string, unknown>;
	run: (args: Record<string, unknown>) => Promise<{ content: Array<{ type: string; text?: string; data?: string; mimeType?: string }>; isError?: boolean }>;
}

function ulid(): string {
	let t = Date.now();
	let out = "";
	for (let i = 0; i < 10; i++) {
		out = ALPHABET[t % 32] + out;
		t = Math.floor(t / 32);
	}
	const rand = randomBytes(16);
	for (let i = 0; i < 16; i++) out += ALPHABET[rand[i]! & 31];
	return out;
}

function boardToken(): string {
	const direct = (process.env.OMP_BOARD_TOKEN ?? "").trim();
	if (direct) return direct;
	const file =
		(process.env.OMP_BOARD_TOKEN_FILE ?? "").trim() ||
		join((process.env.XDG_CONFIG_HOME ?? "").trim() || join(homedir(), ".config"), "omp-board", "token");
	try {
		return readFileSync(file, "utf8").trim();
	} catch {
		return "";
	}
}

function boardSock(): string {
	const direct = (process.env.OMP_BOARD_SOCK ?? "").trim();
	if (direct) return direct;
	const runtime = (process.env.XDG_RUNTIME_DIR ?? "").trim() || join(homedir(), ".cache");
	return join(runtime, "omp-board", "board.sock");
}

function boardCall(request: Record<string, unknown>): Promise<Record<string, unknown>> {
	const auth = boardToken();
	if (!auth) return Promise.reject(new Error("no board token found"));
	const payload = { v: 1, token: auth, ...request };
	const sock = boardSock();
	return new Promise((resolve, reject) => {
		const socket = createConnection({ path: sock });
		let buf = "";
		let done = false;
		const finish = (ok: boolean, val: unknown) => {
			if (done) return;
			done = true;
			clearTimeout(timer);
			socket.destroy();
			ok ? resolve(val as Record<string, unknown>) : reject(val);
		};
		const timer = setTimeout(() => finish(false, new Error(`board timeout at ${sock}`)), TIMEOUT_MS);
		timer.unref();
		socket.setEncoding("utf8");
		socket.on("connect", () => socket.write(`${JSON.stringify(payload)}\n`));
		socket.on("data", chunk => {
			buf += chunk;
			const nl = buf.indexOf("\n");
			if (nl < 0) {
				if (buf.length > RESPONSE_MAX) finish(false, new Error("board oversized response"));
				return;
			}
			try {
				finish(true, JSON.parse(buf.slice(0, nl)));
			} catch {
				finish(false, new Error("board unreadable response"));
			}
		});
		socket.on("error", err => finish(false, err));
		socket.on("close", () => finish(false, new Error(`board connection closed at ${sock}`)));
	});
}

function textResult(text: string, isError = false) {
	return { content: [{ type: "text", text }], ...(isError ? { isError: true } : {}) };
}

function formatClock(ms: unknown): string {
	const n = Number(ms);
	return n > 0 ? new Date(n).toISOString().slice(5, 16).replace("T", " ") : "none";
}

function formatBoardRead(ans: Record<string, unknown>, claims: boolean): string {
	if (claims) {
		const rows = Array.isArray(ans.claims) ? ans.claims : [];
		if (rows.length === 0) return "no claims";
		const lines = [`${rows.length} claim(s)${ans.truncated ? ", truncated" : ""}`];
		for (const row of rows as Array<Record<string, unknown>>) {
			const state = row.done ? "done" : row.holder ? `held by ${String(row.holder)}` : "free";
			const lease = row.done ? "" : ` epoch ${Number(row.epoch) || 1} lease ${formatClock(row.lease_until)}`;
			lines.push(`${String(row.unit ?? "")} ${state}${lease}${row.mine ? " (yours)" : ""}`);
		}
		return lines.join("\n");
	}
	const posts = Array.isArray(ans.posts) ? ans.posts : [];
	if (posts.length === 0) return "no posts";
	return posts
		.map((p: Record<string, unknown>) => {
			const to = Array.isArray(p.to) && p.to.length ? ` to ${p.to.join(",")}` : "";
			const body = String(p.body ?? p.snippet ?? "").trim();
			return `[${p.seq}] ${formatClock(p.ts)} ${p.author} ${p.topic} hop=${Number(p.hop) || 0} ${p.id}${to}\n  ${body.replaceAll("\n", "\n  ")}`;
		})
		.join("\n");
}

const tools = new Map<string, McpTool>();

const add = (tool: McpTool) => tools.set(tool.name, tool);

add({
	name: "board_read",
	description: "Read the shared coordination board: latest posts, topic tail, search query, single post by id, seq stream, or active claims.",
	inputSchema: {
		type: "object",
		properties: {
			topic: { type: "string" },
			q: { type: "string" },
			id: { type: "string" },
			after_seq: { type: "number" },
			claims: { type: "boolean" },
			limit: { type: "number" },
		},
	},
	run: async args => {
		const req: Record<string, unknown> = { op: "read", max_bytes: 65536 };
		if (args.claims === true) req.claims = true;
		if (typeof args.topic === "string" && args.topic.trim()) req.topic = args.topic.trim();
		if (typeof args.q === "string" && args.q.trim()) req.q = args.q.trim();
		if (typeof args.id === "string" && args.id.trim()) req.id = args.id.trim();
		if (typeof args.after_seq === "number") req.after_seq = Math.max(0, Math.floor(args.after_seq));
		if (typeof args.limit === "number") req.limit = Math.max(1, Math.min(200, Math.floor(args.limit)));
		const ans = await boardCall(req);
		if (!ans.ok) return textResult(`board: ${String(ans.detail || ans.error || "failed")}`, true);
		return textResult(formatBoardRead(ans, req.claims === true));
	},
});

add({
	name: "board_post",
	description: "Append a post to the shared coordination board. Optional `to` wakes up to 3 bots.",
	inputSchema: {
		type: "object",
		required: ["topic", "body"],
		properties: {
			topic: { type: "string" },
			body: { type: "string" },
			to: { type: "array", items: { type: "string" } },
			reply_to: { type: "string" },
		},
	},
	run: async args => {
		const topic = String(args.topic ?? "").trim();
		const body = String(args.body ?? "");
		if (!topic || !body.trim()) return textResult("board_post needs topic and body", true);
		const to = Array.isArray(args.to) ? args.to.map(x => String(x).trim()).filter(Boolean) : [];
		const req: Record<string, unknown> = { op: "post", id: ulid(), topic, to, body };
		if (typeof args.reply_to === "string" && args.reply_to.trim()) req.reply_to = args.reply_to.trim();
		const ans = await boardCall(req);
		if (!ans.ok) return textResult(`not posted: ${String(ans.detail || ans.error || "failed")}`, true);
		return textResult(`posted seq=${ans.seq} id=${ans.id} topic=${ans.topic}`);
	},
});

const HOLDER_ID = ulid();
const leases = new Map<string, { epoch: number; until: number }>();

function topicOf(unit: string): string {
	const run = unit.indexOf("/run=");
	if (run >= 0) return unit.slice(0, run);
	const colon = unit.indexOf(":");
	return colon >= 0 ? unit.slice(0, colon) : unit;
}

function denied(ans: Record<string, unknown>): string {
	if (ans.reason === "missing") return "there is no claim row for that unit";
	if (ans.reason === "done") return `unit is marked done; reopen it only if the work must be redone${ans.mine ? "" : ` (last holder ${String(ans.holder || "unknown")})`}`;
	return `held by ${String(ans.holder || "another bot")} until ${formatClock(ans.lease_until)} (epoch ${Number(ans.epoch) || 1})${ans.mine ? "; your other session holds it" : ""}`;
}

async function discover(topic: string, unit: string): Promise<{ epoch: number; until: number } | undefined> {
	const ans = await boardCall({ op: "read", topic, claims: true, limit: 500 });
	const rows = Array.isArray(ans.claims) ? ans.claims : [];
	const row = rows.find((item: Record<string, unknown>) => item?.unit === unit && item.mine);
	if (!row || !Number(row.epoch)) return undefined;
	return { epoch: Number(row.epoch), until: Number(row.lease_until) || 0 };
}

add({
	name: "board_claim",
	description: "Take or renew a leased claim on a board work unit.",
	inputSchema: {
		type: "object",
		required: ["unit"],
		properties: {
			unit: { type: "string" },
			ttl_ms: { type: "number" },
			reopen: { type: "boolean" },
		},
	},
	run: async args => {
		const unit = String(args.unit ?? "").trim();
		if (!unit) return textResult("board_claim needs unit", true);
		if (Buffer.byteLength(unit) > 256) return textResult("unit is longer than 256 bytes", true);
		const topic = topicOf(unit);
		const held = leases.get(unit);
		const req: Record<string, unknown> = {
			op: "claim",
			topic,
			unit,
			holder_id: HOLDER_ID,
			ttl_ms: typeof args.ttl_ms === "number" ? Math.max(1000, Math.min(600000, Math.floor(args.ttl_ms))) : 180000,
		};
		if (args.reopen === true) req.reopen = true;
		else if (held && held.until > Date.now()) req.epoch = held.epoch;
		const ans = await boardCall(req);
		if (!ans.ok) return textResult(`not claimed: ${String(ans.detail || ans.error || "failed")}`, true);
		if (ans.acquired === false || ans.renewed === false || ans.reopened === false) {
			leases.delete(unit);
			return textResult(`not claimed: ${denied(ans)}`, true);
		}
		const epoch = Number(ans.epoch) || Number(held?.epoch) || 0;
		const until = Number(ans.lease_until) || Number(held?.until) || 0;
		if (epoch) leases.set(unit, { epoch, until });
		return textResult(`holding ${unit} (${topic}) epoch ${epoch}, lease until ${formatClock(until)}`);
	},
});

add({
	name: "board_release",
	description: "Release or complete a held board work unit claim.",
	inputSchema: {
		type: "object",
		required: ["unit"],
		properties: {
			unit: { type: "string" },
			done: { type: "boolean" },
		},
	},
	run: async args => {
		const unit = String(args.unit ?? "").trim();
		if (!unit) return textResult("board_release needs unit", true);
		const topic = topicOf(unit);
		const held = leases.get(unit) ?? (await discover(topic, unit));
		if (!held) return textResult(`you hold no lease on ${unit} in this session, so there is nothing to release`, true);
		const ans = await boardCall({ op: "release", topic, unit, holder_id: HOLDER_ID, epoch: held.epoch, done: args.done === true });
		leases.delete(unit);
		if (!ans.ok) return textResult(`not released: ${String(ans.detail || ans.error || "failed")}`, true);
		if (ans.released === false) {
			if (ans.reason === "missing") return textResult(`not released: no claim row for ${unit} any more`, true);
			const where = ans.done ? "it is marked done" : `${String(ans.holder || "another bot")} holds it at epoch ${Number(ans.epoch) || 1}`;
			return textResult(`not released: your lease is stale; ${where}`, true);
		}
		return textResult(`released ${unit}${args.done === true ? " as done" : ""} (epoch ${Number(ans.epoch) || held.epoch})`);
	},
});

add({
	name: "optchat_view",
	description: "Read the current pinned optchat memory tree summary of recent sessions and chats. Optional query filters matching lines (case-insensitive).",
	inputSchema: {
		type: "object",
		properties: {
			query: { type: "string" },
		},
	},
	run: async args => {
		const view = readView(STORE);
		const q = typeof args.query === "string" ? args.query.trim().toLowerCase() : "";
		if (!q) return textResult(view);
		const matches = view.split("\n").filter(line => line.toLowerCase().includes(q));
		return textResult(matches.length ? matches.join("\n") : `no optchat lines matching "${q}"`);
	},
});

const noop = () => {};
optchat({
	on: noop,
	events: { on: noop },
	appendEntry: noop,
	getSessionName: () => undefined,
	registerTool(def: {
		name: string;
		description: string;
		parameters: Record<string, unknown>;
		execute: (id: string, params: Record<string, unknown>) => Promise<{ content: Array<{ type: string; text?: string; data?: string; mimeType?: string }> }>;
	}) {
		add({
			name: def.name,
			description: def.description,
			inputSchema: def.parameters,
			run: async args => def.execute("mcp", args),
		});
	},
} as never);

function send(msg: Record<string, unknown>): void {
	process.stdout.write(`${JSON.stringify(msg)}\n`);
}

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on("line", async raw => {
	const trimmed = raw.trim();
	if (!trimmed) return;
	let req: { jsonrpc?: string; id?: unknown; method?: string; params?: Record<string, unknown> };
	try {
		req = JSON.parse(trimmed);
	} catch {
		return;
	}
	const { id, method, params } = req;
	if (id === undefined) return;
	try {
		if (method === "initialize") {
			send({
				jsonrpc: "2.0",
				id,
				result: {
					protocolVersion: String(params?.protocolVersion ?? "2024-11-05"),
					capabilities: { tools: {} },
					serverInfo: { name: "omp-domain", version: "1.0.0" },
				},
			});
		} else if (method === "ping") {
			send({ jsonrpc: "2.0", id, result: {} });
		} else if (method === "tools/list") {
			send({
				jsonrpc: "2.0",
				id,
				result: {
					tools: [...tools.values()].map(t => ({
						name: t.name,
						description: t.description,
						inputSchema: t.inputSchema,
					})),
				},
			});
		} else if (method === "tools/call") {
			const name = String(params?.name ?? "");
			const tool = tools.get(name);
			if (!tool) {
				send({ jsonrpc: "2.0", id, error: { code: -32602, message: `unknown tool: ${name}` } });
				return;
			}
			const res = await tool.run((params?.arguments as Record<string, unknown>) ?? {});
			send({ jsonrpc: "2.0", id, result: res });
		} else {
			send({ jsonrpc: "2.0", id, error: { code: -32601, message: `method not found: ${method}` } });
		}
	} catch (err) {
		send({
			jsonrpc: "2.0",
			id,
			result: textResult(err instanceof Error ? err.message : String(err), true),
		});
	}
});
