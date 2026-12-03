import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";
import * as fs from "node:fs";
import * as path from "node:path";
import { type ReadParams, type SearchParams, readLogTail, readMemory, searchMemory, syncIndex } from "./index.ts";
import {
	DIR,
	type EventRecord,
	type ImageRef,
	type PinState,
	type Store,
	bytes,
	capText,
	makeSpillId,
	open,
	readPin,
	redact,
	renderMemoryView,
	resolveBotDir,
	safeAppend,
	safeMkdir,
	saveImage,
	writePin,
	writeSpill,
} from "./store.ts";

export const CACHE_TTL_MS = 5 * 60_000;

const PIN = "optchat-pin";
const LIFECYCLE = "task:subagent:lifecycle";
const PRIME = 20_000;
const IMAGE = 4_800;
const DEFAULT_LIMIT_TOKENS = 128_000;
const HARD_ROLL_RATIO = 0.85;
const HARD_KEEP_RATIO = 0.45;
const IDLE_KEEP_RATIO = 0.2;
const IDLE_KEEP_MAX_TOKENS = 8_000;
const MAX_HISTORICAL_PART_CHARS = 16_000;
const AGY_LIMIT_BYTES = 120_000;
const AGY_OVERHEAD_BYTES = 2_048;
const AGY_HEADROOM_BYTES = 16_000;
const MAX_TAIL_BYTES = 4_096;
const SPILL_HEAD_CHARS = 2_000;
const SPILL_TAIL_CHARS = 1_000;
const SPILL_SKIP_TOOLS = new Set(["memory_search", "memory_read", "ask"]);

const leads = new Map<string, Promise<void>>();
const views = new Map<string, PinState>();

interface Block {
	type: string;
	text?: string;
	data?: string;
	mimeType?: string;
	name?: string;
	id?: string;
	thinking?: string;
	arguments?: unknown;
}

interface Run {
	id: string;
	description?: string;
	status: string;
	sessionFile?: string;
}

interface Logged {
	role: string;
	customType?: string;
	content?: unknown;
	attribution?: string;
	stopReason?: string;
	toolName?: string;
	toolCallId?: string;
	isError?: boolean;
	details?: { question?: unknown };
	usage?: { totalTokens?: number };
	timestamp?: number;
}

function envNum(name: string, fallback: number): number {
	const raw = process.env[name];
	if (raw === undefined || raw === "") return fallback;
	const n = Number(raw);
	return Number.isFinite(n) && n >= 0 ? n : fallback;
}

function joinText(content: unknown): string {
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";
	return content
		.map((block: Block) => (block?.type === "text" ? (block.text ?? "") : block?.type === "image" ? "[image]" : ""))
		.filter(Boolean)
		.join("\n");
}

function blocks(content: unknown): Block[] {
	return typeof content === "string" ? [{ type: "text", text: content }] : Array.isArray(content) ? (content as Block[]) : [];
}

function askText(message: Logged): string {
	if (message.role !== "toolResult" || message.toolName !== "ask") return "";
	const answer = joinText(message.content).trim();
	const question = message.details?.question;
	return answer && typeof question === "string" ? `Asked: ${question}\n${answer}` : answer;
}

function replied(message: Logged): boolean {
	return message.role === "assistant" && message.stopReason !== "error" && message.stopReason !== "aborted";
}

function imagesOf(content: unknown): { data: string; mimeType: string }[] {
	if (!Array.isArray(content)) return [];
	const out: { data: string; mimeType: string }[] = [];
	for (const block of content as Block[]) {
		if (block?.type === "image" && typeof block.data === "string" && typeof block.mimeType === "string") {
			out.push({ data: block.data, mimeType: block.mimeType });
		}
	}
	return out;
}

function chatName(title: string | undefined, session: string): string {
	const plain = (title ?? "").replace(/[^\x20-\x7e]/g, "").trim();
	const code = /^([A-Z0-9][A-Z0-9_-]{1,11}):\s/.exec(plain)?.[1];
	if (code) return code;
	if (plain) return plain.slice(0, 32).trimEnd();
	return `chat ${session.slice(-6)}`;
}

function sized(message: unknown): number {
	let images = 0;
	const json = JSON.stringify(message, (_key, value) => {
		if (value?.type !== "image" || typeof value.data !== "string") return value;
		images++;
		return undefined;
	});
	return bytes(json ?? "") + images * IMAGE;
}

function tokensOf(message: unknown): number {
	return Math.ceil(sized(message) / 4);
}

function turnStart(messages: Logged[]): number {
	const last = messages.findLastIndex((m) => m.role === "user");
	if (last < 0) return -1;
	let start = last;
	for (let k = last - 1; k >= 0; k--) {
		if (replied(messages[k]!)) break;
		if (messages[k]!.role === "user") start = k;
	}
	return start;
}

function clipHistoryBytes(text: string): number {
	if (text.length <= MAX_HISTORICAL_PART_CHARS) return bytes(text);
	return bytes(text.slice(0, MAX_HISTORICAL_PART_CHARS)) + 48;
}

function replayMessageBytes(message: Logged): number {
	let total = 48;
	if (typeof message.content === "string") {
		total += clipHistoryBytes(message.content);
		return total;
	}
	if (Array.isArray(message.content)) {
		for (const part of message.content as Block[]) {
			if (part.type === "text" && typeof part.text === "string") total += clipHistoryBytes(part.text);
			else if (part.type === "image") total += 256;
			else if (part.type === "thinking" && typeof part.thinking === "string") total += clipHistoryBytes(part.thinking) + 24;
			else if (part.type === "toolCall") total += clipHistoryBytes(JSON.stringify(part.arguments ?? null)) + 96;
		}
	}
	return total;
}

function replayHistoryBytes(messages: Logged[]): number {
	let total = 0;
	for (const m of messages) total += replayMessageBytes(m);
	return total;
}

function replayTrailingBytes(messages: Logged[]): number {
	let total = 0;
	for (const m of messages) {
		if (typeof m.content === "string") total += bytes(m.content);
		else if (Array.isArray(m.content)) {
			for (const part of m.content as Block[]) {
				if (part.type === "text" && typeof part.text === "string") total += bytes(part.text);
				else if (part.type === "image") total += 256;
			}
		}
	}
	return total;
}

function frame(messages: Logged[], at: number, view: string, pinnedAt: number): Logged[] {
	const head = view.trim() ? [{ type: "text", text: view }] : [];
	const turn = turnStart(messages);
	const recentTurns = messages.slice(at);
	if (turn >= 0 && turn < at) {
		const prompt: Block[] = [];
		for (let k = turn; k < at; k++) {
			if (replied(messages[k]!)) break;
			if (messages[k]!.role === "user") prompt.push(...blocks(messages[k]!.content));
		}
		const asks = messages
			.slice(turn, at)
			.map(askText)
			.filter(Boolean)
			.map((text) => ({ type: "text", text }));
		recentTurns.unshift({ ...messages[turn]!, content: [...prompt, ...asks] });
	}
	if (head.length === 0) return recentTurns;
	const first = recentTurns[0];
	if (first?.role !== "user") return [{ role: "user", content: head, timestamp: pinnedAt }, ...recentTurns];
	return [{ ...first, content: [...head, ...blocks(first.content)] }, ...recentTurns.slice(1)];
}

function estimateTokens(out: Logged[], system: number, pinnedAt: number): number {
	let total = 0;
	for (let k = out.length - 1; k >= 0; k--) {
		const used = out[k]!.role === "assistant" && (out[k]!.timestamp ?? 0) > pinnedAt ? (out[k]!.usage?.totalTokens ?? 0) : 0;
		if (used > 0) return total + used;
		total += tokensOf(out[k]);
	}
	return total + system;
}

function branchPins(ctx: ExtensionContext): PinState[] {
	try {
		return ctx.sessionManager
			.getBranch()
			.filter((entry) => entry.type === "custom" && entry.customType === PIN)
			.map((entry) => (entry as { data?: PinState }).data)
			.filter(
				(p): p is PinState =>
					Boolean(p) &&
					p!.v === 3 &&
					typeof p!.view === "string" &&
					typeof p!.pinnedAt === "number" &&
					typeof p!.lastRequestAt === "number",
			);
	} catch {
		return [];
	}
}

function rowsOf(store: Store, message: Logged, session: string, name: string, spills: Map<string, string>): string[] {
	const time = typeof message.timestamp === "number" ? message.timestamp : Date.now();
	const images = imagesOf(message.content)
		.map((img) => saveImage(store, img.data, img.mimeType))
		.filter((ref): ref is ImageRef => ref !== undefined);
	const out: EventRecord[] = [];
	if (message.role === "user") {
		const text = redact(joinText(message.content)).trim();
		if (text) {
			out.push({
				v: 2,
				ts: time,
				role: message.attribution === "agent" ? "work" : "user",
				session,
				name,
				text: capText(text),
				...(images.length ? { images } : {}),
			});
		}
	} else if (replied(message)) {
		const content = Array.isArray(message.content) ? (message.content as Block[]) : [];
		const text = redact(
			content
				.filter((b) => b.type === "text")
				.map((b) => b.text ?? "")
				.join("\n\n")
				.trim(),
		);
		if (text) {
			out.push({
				v: 2,
				ts: time,
				role: "assistant",
				session,
				name,
				final: message.stopReason !== "toolUse",
				text: capText(text),
				...(images.length ? { images } : {}),
			});
		}
	} else if (message.role === "toolResult") {
		const ask = askText(message);
		if (ask) {
			out.push({
				v: 2,
				ts: time,
				role: "user",
				session,
				name,
				text: capText(redact(ask)),
			});
		} else {
			const spill = message.toolCallId ? spills.get(message.toolCallId) : undefined;
			if (message.toolCallId && spill) spills.delete(message.toolCallId);
			const text = redact(joinText(message.content)).trim();
			if (text || spill) {
				out.push({
					v: 2,
					ts: time,
					role: "tool",
					session,
					name,
					tool: message.toolName,
					ok: !message.isError,
					...(spill ? { spill } : {}),
					text: capText(text, 4_000),
					...(images.length ? { images } : {}),
				});
			}
		}
	}
	return out.map((rec) => `${JSON.stringify(rec)}\n`);
}

function chooseAnchor(messages: Logged[], ts: number, keepTokens: number, tokenScale = 1): number {
	const capIndex = ts >= 0 ? ts : messages.length - 1;
	if (capIndex <= 0) return 0;
	const cost = (m: Logged) => Math.ceil(tokensOf(m) * tokenScale);
	let tokens = 0;
	for (let k = capIndex; k < messages.length; k++) tokens += cost(messages[k]!);
	let pick = capIndex;
	let pending = 0;
	for (let k = capIndex - 1; k >= 0; k--) {
		pending += cost(messages[k]!);
		if (messages[k]!.role === "user") {
			if (tokens + pending > keepTokens) break;
			tokens += pending;
			pending = 0;
			pick = k;
		}
	}
	return pick;
}

function nextUserIndex(messages: Logged[], from: number, maxIndex: number): number {
	for (let k = from + 1; k <= maxIndex; k++) {
		if (messages[k]!.role === "user") return k;
	}
	return maxIndex;
}

export default function optchat(pi: ExtensionAPI): void {
	const store = open(process.env.OPTCHAT_DIR || DIR);
	const botName = process.env.OPTCHAT_BOT;
	const botsRoot = process.env.OPTCHAT_BOTS;
	const botStores = new Map<string, Store>();

	let enabled = false;
	let currentPin: PinState | undefined;
	let lastPinDiskTouchAt = 0;
	let isFirstAfterStart = true;
	let home: { session: string; dir: string } | undefined;
	let fork: { self: string; parent: string } | undefined;
	let release: (() => void) | undefined;
	let primed = false;
	const recentSpills = new Map<string, string>();

	const active = (ctx: ExtensionContext) => enabled && ctx.agent?.kind === "main";
	const result = (text: string) => ({ content: [{ type: "text" as const, text }] });
	const which: Record<string, Record<string, unknown>> = botsRoot ? { bot: { type: "string" } } : {};
	const whose = botsRoot ? "; with bot, read another bot's memory read-only" : "";

	function resolveTargetStore(bot: string | undefined): Store | string {
		if (!bot || bot === botName) return store;
		const dir = resolveBotDir(bot, botsRoot);
		if (!dir) return `No bot named ${bot} keeps a memory.`;
		let cached = botStores.get(dir);
		if (!cached) {
			cached = open(dir);
			botStores.set(dir, cached);
		}
		return cached;
	}

	pi.registerTool({
		name: "memory_search",
		label: "Search memory",
		loadMode: "essential",
		description: `Search full conversation history and spilled tool logs using FTS5 BM25 keywords (mode="fts", default) or exact case-insensitive substring/hash/path match (mode="literal")${whose}. Returns compact [#eventId] hits; use memory_read to expand.`,
		parameters: {
			type: "object",
			additionalProperties: false,
			required: ["query"],
			properties: {
				query: { type: "string" },
				mode: { type: "string", enum: ["fts", "literal"] },
				role: { type: "string", enum: ["user", "assistant", "tool", "work"] },
				session: { type: "string" },
				since: { anyOf: [{ type: "string" }, { type: "number" }] },
				until: { anyOf: [{ type: "string" }, { type: "number" }] },
				sort: { type: "string", enum: ["relevance", "recent"] },
				limit: { type: "number" },
				...which,
			},
		},
		async execute(_toolCallId, params) {
			const input = (params ?? {}) as SearchParams & { bot?: string };
			const target = resolveTargetStore(input.bot);
			if (typeof target === "string") return result(target);
			return result(searchMemory(target, input));
		},
	});

	pi.registerTool({
		name: "memory_read",
		label: "Read memory",
		loadMode: "essential",
		description: `Read an exact memory event by eventId (with optional before/after neighbors) or a spilled tool output by spillId (with byte offset/limit)${whose}.`,
		parameters: {
			type: "object",
			additionalProperties: false,
			properties: {
				eventId: { type: "number" },
				spillId: { type: "string" },
				before: { type: "number" },
				after: { type: "number" },
				offset: { type: "number" },
				limit: { type: "number" },
				...which,
			},
		},
		async execute(_toolCallId, params) {
			const input = (params ?? {}) as ReadParams & { bot?: string };
			const target = resolveTargetStore(input.bot);
			if (typeof target === "string") return result(target);
			return { content: readMemory(target, input) };
		},
	});

	function backfill(ctx: ExtensionContext): void {
		const session = ctx.sessionManager.getSessionId();
		const file = path.join(store.log, `${session}.jsonl`);
		if (fs.existsSync(file)) return;
		const who = botName ?? chatName(pi.getSessionName(), session);
		const rows = ctx.sessionManager
			.getBranch()
			.flatMap((entry) => (entry.type === "message" ? rowsOf(store, entry.message as Logged, session, who, recentSpills) : []));
		if (rows.length > 0) safeAppend(file, rows.join(""));
	}

	function buildInteractivePin(sessionId: string, includeTail = false): PinState {
		const tail = includeTail ? readLogTail(store, sessionId, Number.POSITIVE_INFINITY, MAX_TAIL_BYTES) : "";
		const view = renderMemoryView(tail);
		const now = Date.now();
		return {
			v: 3,
			sessionId,
			anchorTs: 0,
			pinnedAt: now,
			lastRequestAt: now,
			view,
		};
	}

	function interactivePinned(ctx: ExtensionContext): PinState {
		const sessionId = ctx.sessionManager.getSessionId();
		if (currentPin && currentPin.sessionId === sessionId) return currentPin;
		let pin = branchPins(ctx).at(-1) ?? readPin(store, sessionId);
		if (!pin) {
			pin = (fork && views.get(fork.parent)) ?? buildInteractivePin(sessionId, false);
			pi.appendEntry(PIN, pin);
		}
		currentPin = pin;
		views.set(sessionId, pin);
		return pin;
	}

	function start(ctx: ExtensionContext): void {
		currentPin = undefined;
		isFirstAfterStart = true;
		const main = ctx.agent?.kind === "main";
		const file = ctx.sessionManager.getSessionFile();
		const parent = ctx.sessionManager.getHeader()?.parentSession;
		enabled = (!main || ctx.mode === "tui" || ctx.mode === "rpc") && file !== undefined;
		home = enabled && main && file !== undefined ? { session: ctx.sessionManager.getSessionId(), dir: file.replace(/\.jsonl$/, "") } : undefined;
		fork = enabled && !main && parent ? { self: ctx.sessionManager.getSessionId(), parent: path.basename(parent, ".jsonl").split("_").at(-1) ?? parent } : undefined;
		if (enabled && !main) interactivePinned(ctx);
		if (!home) return;
		safeMkdir(store.log);
		if (botName !== undefined) {
			backfill(ctx);
			currentPin = readPin(store, home.session);
		} else {
			interactivePinned(ctx);
		}
		try {
			syncIndex(store, 1);
		} catch {}
	}

	pi.on("session_start", async (_event, ctx) => start(ctx));
	pi.on("session_switch", async (_event, ctx) => start(ctx));

	pi.on("session_compact", async (_event, ctx) => {
		if (!active(ctx) || botName !== undefined) return;
		const sessionId = ctx.sessionManager.getSessionId();
		const next = buildInteractivePin(sessionId, true);
		currentPin = next;
		views.set(sessionId, next);
		pi.appendEntry(PIN, next);
	});

	pi.on("tool_result", async (event, ctx) => {
		if (!active(ctx)) return undefined;
		const toolName = event.toolName ?? "";
		if (SPILL_SKIP_TOOLS.has(toolName)) return undefined;
		const threshold = envNum("OPTCHAT_SPILL_THRESHOLD", 12_000);
		const content = event.content;
		if (!Array.isArray(content) || content.length === 0) return undefined;
		const toolCallId = event.toolCallId;
		let changed = false;
		const nextContent = content.map((block) => {
			if (block?.type !== "text" || typeof block.text !== "string" || block.text.length <= threshold) return block;
			const spillId = writeSpill(store, makeSpillId(toolCallId), block.text);
			if (!spillId) return block;
			if (toolCallId) {
				if (recentSpills.size > 256) recentSpills.clear();
				recentSpills.set(toolCallId, spillId);
			}
			changed = true;
			const safeText = redact(block.text);
			const head = safeText.slice(0, SPILL_HEAD_CHARS);
			const tail = safeText.slice(Math.max(SPILL_HEAD_CHARS, safeText.length - SPILL_TAIL_CHARS));
			const omitted = Math.max(0, safeText.length - head.length - tail.length);
			return {
				...block,
				text: `${head}\n\n[... ${omitted} chars spilled to spill:${spillId}; call memory_read({ spillId: "${spillId}", offset: 0, limit: 8000 }) to inspect ...]\n\n${tail}`,
			};
		});
		return changed ? { content: nextContent } : undefined;
	});

	pi.events.on(LIFECYCLE, (data) => {
		const run = data as Run;
		if (home === undefined || !run.sessionFile || path.dirname(run.sessionFile) !== home.dir) return;
		if (run.status !== "completed" && run.status !== "failed" && run.status !== "aborted") return;
		let report = "";
		try {
			report = fs.readFileSync(run.sessionFile.replace(/\.jsonl$/, ".md"), "utf8").trim();
		} catch {}
		const head = `Helper ${run.id}${run.description ? ` (${run.description})` : ""}`;
		const text = redact(run.status === "completed" ? `${head} reported:\n${report}` : `${head} ${run.status} before reporting.`);
		const row: EventRecord = {
			v: 2,
			ts: Date.now(),
			role: "work",
			session: `${home.session}.${run.id}`,
			name: botName ?? chatName(pi.getSessionName(), home.session),
			text: capText(text),
		};
		safeAppend(path.join(store.log, `${home.session}.${run.id}.jsonl`), `${JSON.stringify(row)}\n`);
	});

	pi.on("message_end", async (event, ctx) => {
		if (event.message.role === "assistant") {
			release?.();
			release = undefined;
		}
		if (!active(ctx)) return;
		const session = ctx.sessionManager.getSessionId();
		const who = botName ?? chatName(pi.getSessionName(), session);
		const rows = rowsOf(store, event.message as Logged, session, who, recentSpills);
		if (rows.length > 0) {
			safeAppend(path.join(store.log, `${session}.jsonl`), rows.join(""));
		}
	});

	pi.on("before_provider_request", async (event, ctx) => {
		if (active(ctx) && botName !== undefined && currentPin) {
			const now = Date.now();
			currentPin = { ...currentPin, lastRequestAt: now };
			views.set(currentPin.sessionId, currentPin);
			if (now - lastPinDiskTouchAt >= 15_000) {
				writePin(store, currentPin.sessionId, currentPin);
				lastPinDiskTouchAt = now;
			}
		}
		if (fork === undefined) return undefined;
		const meta = (event.payload as { metadata?: { user_id?: unknown } } | undefined)?.metadata;
		if (typeof meta?.user_id === "string") meta.user_id = meta.user_id.replaceAll(fork.self, fork.parent);
		if (!primed) {
			primed = true;
			const key = `${fork.parent}\0${ctx.agent?.name}\0${ctx.model?.provider}/${ctx.model?.id}\0${interactivePinned(ctx).pinnedAt}`;
			const lead = leads.get(key);
			if (lead) await Promise.race([lead, Bun.sleep(PRIME)]);
			else {
				const gate = Promise.withResolvers<void>();
				leads.set(key, gate.promise);
				release = gate.resolve;
			}
		}
		return event.payload;
	});

	async function botContext(messages: Logged[], sessionId: string, ctx: ExtensionContext): Promise<Logged[]> {
		if (messages.length === 0) return messages;
		const now = Date.now();

		let pin = currentPin && currentPin.sessionId === sessionId ? currentPin : readPin(store, sessionId);
		let at = -1;
		if (pin) {
			at = messages.findIndex((m) => (m.timestamp ?? 0) >= pin!.anchorTs);
			if (at >= 0) {
				while (at < messages.length && messages[at]!.role === "toolResult") at++;
			}
		}
		const mustRoll = !pin || at < 0 || at >= messages.length;
		const ts = turnStart(messages);
		const lastUser = messages.findLastIndex((m) => m.role === "user");
		const isNewTurn =
			lastUser >= 0 &&
			(mustRoll || at < ts) &&
			!messages.slice(lastUser + 1).some((m) => replied(m) || m.role === "toolResult");

		const idleMs = pin ? Math.max(0, now - pin.lastRequestAt) : Number.POSITIVE_INFINITY;
		const firstAfterStart = isFirstAfterStart;
		isFirstAfterStart = false;

		const span = ctx.model?.contextWindow ?? 0;
		const limit = span > 0 ? Math.max(1, span - Math.min(ctx.model?.maxTokens ?? span, Math.floor(span / 4))) : DEFAULT_LIMIT_TOKENS;
		const systemTokens = tokensOf(ctx.getSystemPrompt?.() ?? "");

		const hardTriggerTokens = Math.floor(limit * HARD_ROLL_RATIO);
		const hardTargetTokens = Math.floor(limit * HARD_KEEP_RATIO);
		const idleTargetTokens = Math.min(Math.floor(limit * IDLE_KEEP_RATIO), IDLE_KEEP_MAX_TOKENS);

		const viewOverhead = (target: number) => Math.min(Math.ceil((MAX_TAIL_BYTES + 256) / 4), Math.floor(target * 0.2));
		const hardKeepBudget = Math.max(0, hardTargetTokens - systemTokens - viewOverhead(hardTargetTokens));
		const idleKeepBudget = Math.max(0, idleTargetTokens - systemTokens - viewOverhead(idleTargetTokens));

		const isAgyCold = ctx.model?.provider === "antigravity-cli" && (idleMs > CACHE_TTL_MS || firstAfterStart);
		const trailingBytes = ts >= 0 ? replayTrailingBytes(messages.slice(ts)) : 0;
		const historyBudget = Math.max(0, AGY_LIMIT_BYTES - trailingBytes - AGY_OVERHEAD_BYTES - AGY_HEADROOM_BYTES);

		const coldByteOverflow =
			!mustRoll &&
			isAgyCold &&
			isNewTurn &&
			ts >= 0 &&
			at < ts &&
			bytes(pin!.view) + replayHistoryBytes(messages.slice(at, ts)) > historyBudget;

		let currentNeed = 0;
		let tokenScale = 1;
		if (!mustRoll) {
			const candidateOut = frame(messages, at, pin!.view, pin!.pinnedAt);
			currentNeed = estimateTokens(candidateOut, systemTokens, pin!.pinnedAt);
			let rawMsgTokens = 0;
			for (let k = at; k < messages.length; k++) rawMsgTokens += tokensOf(messages[k]);
			const msgNeed = Math.max(0, currentNeed - systemTokens - tokensOf(pin!.view));
			if (rawMsgTokens > 0 && msgNeed > rawMsgTokens) tokenScale = msgNeed / rawMsgTokens;
		}

		const emergencyRoll = !mustRoll && currentNeed > limit;
		const hardRoll = !mustRoll && isNewTurn && currentNeed > hardTriggerTokens;
		const idleAnchor = !mustRoll && isNewTurn && idleMs > CACHE_TTL_MS ? chooseAnchor(messages, ts, idleKeepBudget, tokenScale) : -1;
		const idleRoll = idleAnchor > at;

		const shouldRoll = mustRoll || emergencyRoll || hardRoll || idleRoll || coldByteOverflow;

		if (!shouldRoll && pin) {
			pin = { ...pin, lastRequestAt: now };
			currentPin = pin;
			views.set(sessionId, pin);
			if (now - lastPinDiskTouchAt >= 15_000) {
				writePin(store, sessionId, pin);
				lastPinDiskTouchAt = now;
			}
			return frame(messages, at, pin.view, pin.pinnedAt);
		}

		const buildViewFor = (anchorIdx: number): string => {
			const beforeTs = messages[anchorIdx]?.timestamp ?? Number.POSITIVE_INFINITY;
			const tail = readLogTail(store, sessionId, beforeTs, MAX_TAIL_BYTES);
			return renderMemoryView(tail);
		};

		let newAnchor = idleRoll ? idleAnchor : chooseAnchor(messages, ts, hardKeepBudget, tokenScale);
		let view = buildViewFor(newAnchor);

		if (isAgyCold && ts >= 0) {
			while (newAnchor < ts && bytes(view) + replayHistoryBytes(messages.slice(newAnchor, ts)) > historyBudget) {
				newAnchor = nextUserIndex(messages, newAnchor, ts);
				view = buildViewFor(newAnchor);
			}
		}

		let out = frame(messages, newAnchor, view, now);
		let need = estimateTokens(out, systemTokens, now);
		if (need > limit && ts >= 0 && newAnchor < ts) {
			newAnchor = ts;
			view = buildViewFor(newAnchor);
			out = frame(messages, newAnchor, view, now);
			need = estimateTokens(out, systemTokens, now);
		}
		if (need > limit) {
			const floor = Math.max(newAnchor, Math.max(0, ts));
			let fold = -1;
			let rest = systemTokens + tokensOf(frame(messages, messages.length, view, now)[0] ?? "");
			for (let k = messages.length - 1; k > floor; k--) {
				rest += tokensOf(messages[k]);
				if (rest > limit) break;
				if (replied(messages[k]!) && (fold < 0 || rest <= limit / 2)) fold = k;
			}
			if (fold >= 0) {
				newAnchor = fold;
				view = buildViewFor(newAnchor);
				out = frame(messages, newAnchor, view, now);
				need = estimateTokens(out, systemTokens, now);
			}
			if (span > 0 && need > limit) {
				ctx.abort?.();
				throw new Error(
					`optchat: ${botName} would send about ${need} tokens to ${ctx.model?.provider}/${ctx.model?.id}, past the ${limit} its context window leaves after its output, even with its current run folded`,
				);
			}
		}

		const nextPin: PinState = {
			v: 3,
			sessionId,
			anchorTs: messages[newAnchor]?.timestamp ?? 0,
			pinnedAt: now,
			lastRequestAt: now,
			view,
		};
		currentPin = nextPin;
		views.set(sessionId, nextPin);
		writePin(store, sessionId, nextPin);
		lastPinDiskTouchAt = now;
		return out;
	}

	pi.on("context", async (event, ctx) => {
		if (!enabled) return undefined;
		if (!active(ctx)) {
			const pin = interactivePinned(ctx);
			if (!pin.view.trim()) return undefined;
			return {
				messages: [{ role: "user", content: [{ type: "text" as const, text: pin.view }], timestamp: pin.pinnedAt }, ...event.messages],
			};
		}
		if (botName !== undefined) {
			const messages = await botContext(event.messages as Logged[], ctx.sessionManager.getSessionId(), ctx);
			return { messages: messages as typeof event.messages };
		}
		const pin = interactivePinned(ctx);
		if (!pin.view.trim()) return undefined;
		const block = { type: "text" as const, text: pin.view };
		const idx = event.messages.findIndex((m) => m.role === "user");
		if (idx < 0) return { messages: [{ role: "user", content: [block], timestamp: pin.pinnedAt }, ...event.messages] };
		const first = event.messages[idx] as Extract<(typeof event.messages)[number], { role: "user" }>;
		const content = typeof first.content === "string" ? [{ type: "text" as const, text: first.content }] : first.content;
		return { messages: event.messages.with(idx, { ...first, content: [block, ...content] }) };
	});
}
