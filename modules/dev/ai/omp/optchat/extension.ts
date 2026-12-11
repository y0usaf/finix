import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";
import * as fs from "node:fs";
import * as path from "node:path";
import {
	type Entry,
	type ImageRef,
	type Message,
	Messages,
	PLACEHOLDER,
	STORE,
	type Store,
	Tail,
	bytes,
	flat,
	key,
	line,
	open,
	readImage,
	readState,
	readView,
	saveImage,
	when,
} from "./store.ts";

const PIN = "optchat-pin";
const CAP = 30_000;
const RECENT = 64_000;
const ROW = /^(\d+)\+(\d+)\|/;
const COMPLETED = /<task-result id="([^"]+)"[^>]*status="completed"[^>]*>/g;
const BOT = process.env.OPTCHAT_BOT;
const BOTS = process.env.OPTCHAT_BOTS;
const RAW = 128_000;
const RAW_LARGE = 384_000;
const LARGE_CONTEXT = 500_000;
const IMAGE = 4_800;

const SECRETS: [RegExp, string][] = [
	[/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)/g, "[redacted private key]"],
	[/\b((?:set-)?cookie|(?:proxy-)?authorization)(\\?["']?\s*[:=]\s*\\?["']?)[^"'\\\r\n]+/gi, "$1$2[redacted]"],
	[/\bBearer\s+[\w.~+/=-]{8,}/g, "Bearer [redacted]"],
	[
		/\b([\w.-]*(?:token|secret|passw(?:or)?d|api[_-]?key|access[_-]?key|private[_-]?key|session[_-]?id|credential|cookie|csrf|jwt|auth|hmac|steamLogin)[\w.-]*)(\\?["']?\s*(?:[:=,]|value\s*=)\s*\\?["']?)(?!\d+\b)[\w.~+/=%|-]{12,}/gi,
		"$1$2[redacted]",
	],
	[/(\w+:\/\/)[^\s/:@"'\\]+:[^\s/@"'\\]+@/g, "$1[redacted]@"],
	[
		/\b(?:sk-[\w-]{16,}|gh[pousr]_\w{20,}|github_pat_\w{20,}|glpat-[\w-]{16,}|xox[abprs]-[\w-]{10,}|AKIA[0-9A-Z]{16}|AIza[\w-]{35}|AGE-SECRET-KEY-1[0-9A-Z]{58}|eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{8,})/g,
		"[redacted]",
	],
];
const NAME = /^[\w-][\w.-]*$/;

const LIFECYCLE = "task:subagent:lifecycle";
const RESULT = 2_000;
const PRIME = 20_000;
const leads = new Map<string, Promise<void>>();
const views = new Map<string, Pin>();

interface Pin {
	view: string;
	upto: number;
	time: number;
}

interface Snapshot extends Pin {
	anchor: number;
	anchorIndex: number;
	anchorRole: string | undefined;
	turn: number;
}

interface Block {
	type: string;
	text?: string;
	data?: string;
	mimeType?: string;
	name?: string;
	id?: string;
	arguments?: unknown;
}

type ToolBlock = { type: "text"; text: string } | { type: "image"; data: string; mimeType: string };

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
	isError?: boolean;
	details?: { question?: unknown };
	provider?: string;
	usage?: { totalTokens?: number; contextTokens?: number };
	timestamp?: number;
}

const verbatim = (provider: string | undefined): boolean =>
	provider !== undefined && ((globalThis as unknown as { ompVerbatimProviders?: Set<string> }).ompVerbatimProviders?.has(provider) ?? false);

function contextUsage(message: Logged): number {
	if (verbatim(message.provider)) return 0;
	const usage = message.usage;
	if (!usage) return 0;
	if (typeof usage.contextTokens === "number") return usage.contextTokens > 0 ? usage.contextTokens : 0;
	return usage.totalTokens ?? 0;
}

function joinText(content: unknown): string {
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";
	return content
		.map((block: Block) => (block?.type === "text" ? (block.text ?? "") : block?.type === "image" ? "[image]" : ""))
		.filter(Boolean)
		.join("\n");
}

function redact(text: string): string {
	return SECRETS.reduce((out, [pattern, to]) => out.replace(pattern, to), text);
}

function capText(text: string): string {
	const chars = [...text];
	if (chars.length <= CAP) return text;
	const half = CAP / 2;
	return `${chars.slice(0, half).join("")}\n\n[${chars.length - CAP} characters cut]\n\n${chars.slice(chars.length - half).join("")}`;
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

function settled(message: Logged): boolean {
	if (!replied(message)) return false;
	if (message.stopReason === "toolUse") return false;
	return !Array.isArray(message.content) || !(message.content as Block[]).some((block) => block?.type === "toolCall");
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

function entriesOf(message: Logged): { kind: string; text: string }[] {
	if (message.role === "user") {
		const text = joinText(message.content).trim();
		return text ? [{ kind: message.attribution === "agent" ? "work" : "user", text }] : [];
	}
	if (replied(message)) {
		const content = Array.isArray(message.content) ? (message.content as Block[]) : [];
		const text = content
			.filter((block) => block.type === "text")
			.map((block) => block.text ?? "")
			.join("\n\n")
			.trim();
		return text ? [{ kind: "talk", text }] : [];
	}
	const answer = askText(message);
	return answer ? [{ kind: "user", text: answer }] : [];
}

function chatName(title: string | undefined, session: string): string {
	const plain = (title ?? "").replace(/[^\x20-\x7e]/g, "").trim();
	const code = /^([A-Z0-9][A-Z0-9_-]{1,11}):\s/.exec(plain)?.[1];
	if (code) return code;
	if (plain) return plain.slice(0, 32).trimEnd();
	return `chat ${session.slice(-6)}`;
}

function pins(ctx: ExtensionContext): Pin[] {
	return ctx.sessionManager
		.getBranch()
		.filter((entry) => entry.type === "custom" && entry.customType === PIN)
		.map((entry) => (entry as { data?: Pin }).data)
		.filter((pin): pin is Pin => typeof pin?.view === "string" && typeof pin.upto === "number");
}

function take(): Pin {
	return { view: readView(STORE), upto: readState(STORE)?.messages ?? 0, time: Date.now() };
}

interface Turn {
	file: string;
	from: number;
	to?: number;
}

function said(message: Logged): string {
	const content = Array.isArray(message.content) ? (message.content as Block[]) : [];
	const tool = (name: unknown) => (typeof name === "string" && NAME.test(name) ? name : "tool");
	if (message.role === "assistant") {
		return `talk: ${content
			.map((block) =>
				block.type === "text" ? (block.text ?? "") : block.type === "toolCall" ? `[call ${tool(block.name)}: ${JSON.stringify(block.arguments ?? null).length} characters of arguments omitted]` : "",
			)
			.filter(Boolean)
			.join("\n")}`;
	}
	const text = joinText(message.content);
	if (message.role === "toolResult") {
		const images = content.filter((block) => block?.type === "image").length;
		return `${tool(message.toolName)}: [${message.isError ? "error" : "ok"}, ${text.length} characters in ${text ? text.split("\n").length : 0} lines${images ? `, ${images} images` : ""}; output omitted, raw stays on disk]`;
	}
	if (message.role === "user") return `user: ${text}`;
	return `${tool(message.customType ?? message.role)}: [${text.length} characters omitted, raw stays on disk]`;
}

function messagesIn(data: string): Logged[] {
	const out: Logged[] = [];
	for (const row of data.split("\n")) {
		try {
			const entry = JSON.parse(row) as { type?: string; message?: Logged };
			if (entry.type === "message" && entry.message) out.push(entry.message);
		} catch {}
	}
	return out;
}

function transcript(sessions: string, turn: Turn, step: number, more: (step: number) => string): string {
	const messages = messagesIn(within(sessions, turn.file)?.toString("utf8") ?? "");
	const end = Math.min(turn.to ?? messages.length, messages.length);
	const steps = end - turn.from;
	if (steps <= 0) return "The raw turn is gone from disk.";
	if (!Number.isSafeInteger(step) || step < 0 || step >= steps) return `The raw turn holds steps 0-${steps - 1}.`;
	let at = turn.from + step;
	const out: string[] = [];
	let size = 0;
	for (; at < end; at++) {
		const text = flat(capText(redact(said(messages[at]))));
		if (out.length > 0 && size + bytes(text) >= RECENT) break;
		out.push(`${at - turn.from}|${text}`);
		size += bytes(text) + 1;
	}
	if (at < end) out.push(`${more(at - turn.from)} shows the rest.`);
	return out.join("\n");
}

function lstat(file: string): fs.Stats | undefined {
	try {
		return fs.lstatSync(file);
	} catch {
		return undefined;
	}
}

function rooted(bot: string | undefined): string | undefined {
	if (!BOTS || !bot || !NAME.test(bot)) return undefined;
	try {
		const dir = path.join(BOTS, bot);
		const real = fs.realpathSync(dir);
		return fs.lstatSync(dir).isDirectory() && real === path.join(fs.realpathSync(BOTS), bot) ? real : undefined;
	} catch {
		return undefined;
	}
}

function sessionsOf(root: string | undefined): string | undefined {
	const dir = root && path.join(root, "sessions");
	return dir && lstat(dir)?.isDirectory() ? dir : undefined;
}

function within(root: string, file: string): Buffer | undefined {
	let fd: number | undefined;
	try {
		fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK);
		return fs.fstatSync(fd).isFile() && fs.realpathSync(`/proc/self/fd/${fd}`).startsWith(`${root}/`) ? fs.readFileSync(fd) : undefined;
	} catch {
		return undefined;
	} finally {
		if (fd !== undefined) fs.closeSync(fd);
	}
}

function names(dir: string): string[] {
	try {
		return fs.readdirSync(dir);
	} catch {
		return [];
	}
}

function sources(sessions: string, session: string, time: number): string[] {
	const found: { file: string; own: boolean; late: boolean; mtime: number }[] = [];
	for (const at of [path.join(sessions, "archive"), sessions]) {
		if (!lstat(at)?.isDirectory()) continue;
		for (const name of names(at)) {
			const stat = name.endsWith(".jsonl") ? lstat(path.join(at, name)) : undefined;
			if (!stat?.isFile()) continue;
			const own = name.includes(`_${session}.`);
			const late = stat.mtimeMs >= time;
			if (own || late) found.push({ file: path.join(at, name), own, late, mtime: stat.mtimeMs });
		}
	}
	return found.sort((a, b) => Number(b.own) - Number(a.own) || Number(b.late) - Number(a.late) || a.mtime - b.mtime).map((f) => f.file);
}

function located(sessions: string, message: Message): Turn | undefined {
	const dot = message.session.indexOf(".");
	if (dot >= 0) {
		const session = message.session.slice(0, dot);
		const run = message.session.slice(dot + 1);
		if (!NAME.test(session) || !NAME.test(run)) return undefined;
		for (const name of names(sessions)) {
			if (!name.endsWith(`_${session}`) || !lstat(path.join(sessions, name))?.isDirectory()) continue;
			const file = path.join(sessions, name, `${run}.jsonl`);
			if (lstat(file)?.isFile()) return { file, from: 0 };
		}
		return undefined;
	}
	const mark = `"timestamp":${message.time}`;
	for (const file of sources(sessions, message.session, message.time)) {
		const data = within(sessions, file);
		if (!data || data.indexOf(mark) < 0) continue;
		let from = 0;
		const messages = messagesIn(data.toString("utf8"));
		const talks = (k: number) => entriesOf(messages[k]).some((entry) => entry.kind === "talk");
		for (let k = 0; k < messages.length; k++) {
			if (!entriesOf(messages[k]).length) continue;
			if (messages[k].timestamp === message.time) {
				let to = k + 1;
				while (!talks(to - 1) && to < messages.length) to++;
				return { file, from, to: talks(to - 1) ? to : undefined };
			}
			from = k + 1;
		}
	}
	return undefined;
}

function rowsOf(message: Logged, name: string): string[] {
	const entries = entriesOf(message);
	if (!entries.length) return [];
	const time = typeof message.timestamp === "number" ? message.timestamp : Date.now();
	const images = imagesOf(message.content)
		.map((img) => saveImage(STORE, img.data, img.mimeType))
		.filter((ref): ref is ImageRef => ref !== undefined);
	return entries.map(({ kind, text }) => {
		const entry: Entry = images.length ? { kind, text: capText(text), time, name, images } : { kind, text: capText(text), time, name };
		return `${JSON.stringify(entry)}\n`;
	});
}

function countLines(file: string): number {
	let data: Buffer;
	try {
		data = fs.readFileSync(file);
	} catch {
		return 0;
	}
	let n = 0;
	for (let at = data.indexOf(10); at >= 0; at = data.indexOf(10, at + 1)) n++;
	return n;
}

function sized(message: unknown): number {
	let images = 0;
	const json = JSON.stringify(message, function (key, value) {
		if (this === message && key === "details") return undefined;
		if (value?.type !== "image" || typeof value.data !== "string") return value;
		images++;
		return undefined;
	});
	return bytes(json) + images * IMAGE;
}

const blocks = (content: unknown) => (typeof content === "string" ? [{ type: "text", text: content }] : (content as Block[]));

function turnStart(messages: Logged[]): number {
	const last = messages.findLastIndex((message) => message.role === "user");
	if (last < 0) return -1;
	let start = last;
	for (let k = last - 1; k >= 0; k--) {
		if (settled(messages[k])) break;
		if (messages[k].role === "user") start = k;
	}
	return start;
}

function turnMark(messages: Logged[]): number {
	const turn = turnStart(messages);
	return turn < 0 ? 0 : (messages[turn].timestamp ?? 0);
}

const tokensOf = (message: unknown) => Math.ceil(sized(message) / 4);

class Reader {
	readonly messages: Messages;
	readonly tree: Tail;
	readonly nodes = new Map<string, string>();

	constructor(
		readonly store: Store,
		readonly bot?: string,
		readonly sessions?: string,
	) {
		this.messages = new Messages(store);
		this.tree = new Tail(store.tree);
	}

	call(id: number, step: number): string {
		return `zoom(${JSON.stringify({ id, n: 1, step, ...(this.bot ? { bot: this.bot } : {}) })})`;
	}

	turn(message: Message): Turn | undefined {
		return this.sessions === undefined ? undefined : located(this.sessions, message);
	}

	node(l: number, i: number): string | undefined {
		for (const row of this.tree.read()) {
			if (!row) continue;
			try {
				const parsed = JSON.parse(row) as { l: number; i: number; text: string };
				this.nodes.set(key(parsed.l, parsed.i), parsed.text);
			} catch {}
		}
		return this.nodes.get(key(l, i));
	}

	zoom(id: number, n: number, step?: number): ToolBlock[] {
		const total = readState(this.store)?.messages ?? 0;
		if (
			!Number.isSafeInteger(id) ||
			!Number.isSafeInteger(n) ||
			n < 1 ||
			n > 2 ** 30 ||
			(n & (n - 1)) !== 0 ||
			id < 0 ||
			id % n !== 0 ||
			id + n > total
		) {
			return [{ type: "text", text: `No line ${id}+${n}.` }];
		}
		if (step !== undefined && n !== 1) return [{ type: "text", text: "A raw turn opens from one line: n=1." }];
		if (n === 1) {
			const message = this.messages.get(id);
			if (!message) return [{ type: "text", text: `No message ${id}.` }];
			const turn = this.turn(message);
			if (step !== undefined) {
				return [{ type: "text", text: turn ? transcript(this.sessions as string, turn, step, (at) => this.call(id, at)) : `Line ${id} has no raw turn in this bot's sessions.` }];
			}
			const link = turn ? `\nRaw turn: ${this.call(id, 0)}` : "";
			const out: ToolBlock[] = [{ type: "text", text: `${redact(`${id}+1|${line(message)}`)}${link}` }];
			for (const ref of message.images ?? []) {
				const image = readImage(this.store, ref);
				if (image) out.push(image);
			}
			return out;
		}
		const half = n / 2;
		const l = Math.log2(half);
		return [
			{
				type: "text",
				text: redact([id, id + half].map((at) => `${at}+${half}|${flat(this.node(l, at / half) ?? PLACEHOLDER)}`).join("\n")),
			},
		];
	}

	date(id: number): string {
		const message = this.messages.get(id);
		return message ? when(message.time) : `No message ${id}.`;
	}
}

export default function optchat(pi: ExtensionAPI): void {
	const own = new Reader(STORE, undefined, sessionsOf(rooted(BOT)));
	const readers = new Map<string, Reader>();
	let enabled = false;
	let snap: Snapshot | undefined;
	let home: { session: string; dir: string } | undefined;
	let fork: { self: string; parent: string } | undefined;
	let release: (() => void) | undefined;
	let primed = false;
	const saved = new Set<number>();

	const active = (ctx: ExtensionContext) => enabled && ctx.agent?.kind === "main";
	const result = (text: string) => ({ content: [{ type: "text" as const, text }] });
	const which: Record<string, Record<string, unknown>> = BOTS ? { bot: { type: "string" } } : {};
	const whose = BOTS ? "; with bot, that bot's memory, read-only" : "";

	function reader(bot: string | undefined): Reader | string {
		if (!bot || bot === BOT) return own;
		const root = rooted(bot);
		const dir = root && path.join(root, "optchat");
		if (!dir || !fs.existsSync(path.join(dir, "view.json"))) return `No bot named ${bot} keeps a memory.`;
		let found = readers.get(dir);
		if (found === undefined) {
			found = new Reader(open(dir), bot, sessionsOf(root));
			readers.set(dir, found);
		}
		return found;
	}

	pi.registerTool({
		name: "zoom",
		label: "Zoom memory",
		loadMode: "essential",
		description: `Split memory line id+n in half (n=1: full message)${whose}. With n=1 and step, that line's raw turn in the bot's own sessions from that step; tool calls and results show only name, status and size.`,
		parameters: {
			type: "object",
			additionalProperties: false,
			required: ["id", "n"],
			properties: {
				id: { type: "number" },
				n: { type: "number" },
				step: { type: "number" },
				...which,
			},
		},
		async execute(_toolCallId, params) {
			const input = (params ?? {}) as { id: number; n: number; step?: number; bot?: string };
			const memory = reader(input.bot);
			if (typeof memory === "string") return result(memory);
			return { content: memory.zoom(input.id, input.n, input.step) };
		},
	});

	function backfill(ctx: ExtensionContext): void {
		const file = path.join(STORE.log, `${ctx.sessionManager.getSessionId()}.jsonl`);
		if (!fs.existsSync(file)) {
			const rows = ctx.sessionManager
				.getBranch()
				.flatMap((entry) => (entry.type === "message" ? rowsOf(entry.message as Logged, BOT as string) : []));
			fs.writeFileSync(file, rows.join(""));
		}
		saved.clear();
		for (const row of fs.readFileSync(file, "utf8").split("\n")) {
			try {
				saved.add((JSON.parse(row) as Entry).time);
			} catch {}
		}
	}

	function stored(message: Logged): boolean {
		return entriesOf(message).length > 0 && (typeof message.timestamp !== "number" || saved.has(message.timestamp));
	}

	function repin(messages: Logged[], session: string, floor: number, raw: number): number {
		const state = readState(STORE);
		const view = readView(STORE);
		const rows = view.split("\n");
		const last = rows.findLast((row) => ROW.test(row));
		const match = last === undefined ? null : ROW.exec(last);
		const upto = match === null ? 0 : Number(match[1]) + Number(match[2]);
		const lag = Math.max(0, countLines(path.join(STORE.log, `${session}.jsonl`)) - (state?.seen?.[session] ?? 0));
		let pick = -1;
		let pickNeed = 0;
		let pickLogged = 0;
		let need = lag;
		let logged = 0;
		let size = 0;
		const turn = turnStart(messages);
		for (let k = messages.length - 1; k >= floor; k--) {
			size += sized(messages[k]);
			if (stored(messages[k])) {
				need--;
				logged++;
			}
			if (messages[k].role === "toolResult") continue;
			if (pick >= 0 && k < turn && (size > raw || (pickNeed <= 0 && size > RAW / 2))) break;
			pick = k;
			pickNeed = need;
			pickLogged = logged;
		}

		const hidden = new Set<number>();
		for (let at = upto - 1, left = pickLogged - lag; left > 0 && at >= 0; at--) {
			const message = own.messages.get(at);
			if (message === undefined) break;
			if (message.session !== session) continue;
			hidden.add(at);
			left--;
		}
		const delivered = new Map<string, Map<string, number>>();
		messages.forEach((message, k) => {
			const carries = message.role === "toolResult" ? message.toolName === "task" || message.toolName === "wait" : message.role === "custom" && message.customType === "async-result";
			if (!carries) return;
			for (const result of joinText(message.content).matchAll(COMPLETED)) {
				const seen = delivered.get(result[1]) ?? new Map<string, number>();
				if (!seen.has(result[0])) seen.set(result[0], k);
				delivered.set(result[1], seen);
			}
		});
		const prefix = `${session}.`;
		const reports = new Map<string, number[]>();
		for (let at = 0; at < upto; at++) {
			const message = own.messages.get(at);
			if (message === undefined || !message.session.startsWith(prefix)) continue;
			const id = message.session.slice(prefix.length);
			if (delivered.has(id)) reports.set(id, [...(reports.get(id) ?? []), at]);
		}
		for (const [id, ats] of reports) {
			const ks = [...delivered.get(id)!.values()];
			if (ats.length !== ks.length) continue;
			ats.forEach((at, i) => {
				if (pick >= 0 && ks[i] >= pick) hidden.add(at);
			});
		}
		const kept = rows.filter((row) => {
			const at = ROW.exec(row);
			if (at === null) return true;
			for (let k = Number(at[1]); k < Number(at[1]) + Number(at[2]); k++) if (!hidden.has(k)) return true;
			return false;
		});
		let at = pick < 0 ? 0 : pick;
		while (at < messages.length && messages[at].role === "toolResult") at++;
		snap = {
			view: kept.join("\n"),
			upto,
			time: Date.now(),
			anchor: messages[at]?.timestamp ?? 0,
			anchorIndex: at,
			anchorRole: messages[at]?.role,
			turn: turnMark(messages),
		};
		return at;
	}

	function window(messages: Logged[], raw: number): number {
		if (snap === undefined) return -1;
		const anchor = snap.anchor;
		let at =
			snap.anchorIndex < messages.length &&
			(messages[snap.anchorIndex].timestamp ?? 0) === anchor &&
			messages[snap.anchorIndex].role === snap.anchorRole
				? snap.anchorIndex
				: messages.findIndex((message) => (message.timestamp ?? 0) === anchor && message.role === snap.anchorRole);
		if (at < 0) at = messages.findIndex((message) => (message.timestamp ?? 0) >= anchor);
		if (at < 0) at = messages.length;
		while (at < messages.length && messages[at].role === "toolResult") at++;
		if (at === messages.length) return -1;
		const mark = turnMark(messages);
		if (mark !== snap.turn && at < turnStart(messages)) {
			let size = 0;
			for (let k = at; k < messages.length; k++) size += sized(messages[k]);
			if (size > raw) return -1;
		}
		snap.turn = mark;
		return at;
	}

	function frame(messages: Logged[], at: number): Logged[] {
		const pinned = snap as Snapshot;
		const head = pinned.view.trim() ? [{ type: "text", text: pinned.view }] : [];
		const turn = turnStart(messages);
		const recentTurns = messages.slice(at);
		if (turn >= 0 && turn < at) {
			const prompt: Block[] = [];
			for (let k = turn; k < at; k++) {
				if (settled(messages[k])) break;
				if (messages[k].role === "user") prompt.push(...blocks(messages[k].content));
			}
			const asks = messages
				.slice(turn, at)
				.map(askText)
				.filter(Boolean)
				.map((text) => ({ type: "text", text }));
			recentTurns.unshift({ ...messages[turn], content: [...prompt, ...asks] });
		}
		if (head.length === 0) return recentTurns;
		const first = recentTurns[0];
		if (first?.role !== "user") return [{ role: "user", content: head, timestamp: pinned.time }, ...recentTurns];
		return [{ ...first, content: [...head, ...blocks(first.content)] }, ...recentTurns.slice(1)];
	}

	function tokens(out: Logged[], system: number): number {
		let total = 0;
		for (let k = out.length - 1; k >= 0; k--) {
			const used = out[k].role === "assistant" && (out[k].timestamp ?? 0) > (snap as Snapshot).time ? contextUsage(out[k]) : 0;
			if (used > 0) return total + used;
			total += tokensOf(out[k]);
		}
		return total + system;
	}

	function bot(messages: Logged[], session: string, ctx: ExtensionContext): Logged[] {
		const span = ctx.model?.contextWindow ?? 0;
		const raw = span >= LARGE_CONTEXT ? RAW_LARGE : RAW;
		let at = window(messages, raw);
		if (at < 0) at = repin(messages, session, 0, raw);
		if (span <= 0) return frame(messages, at);
		const limit = span - Math.min(ctx.model.maxTokens ?? span, span / 4);
		const system = tokensOf(ctx.getSystemPrompt() ?? "");
		let out = frame(messages, at);
		let need = tokens(out, system);
		if (need <= limit) return out;
		const floor = Math.max(at, turnStart(messages));
		let fold = -1;
		let rest = system + tokensOf(frame(messages, messages.length)[0] ?? "");
		for (let k = messages.length - 1; k > floor; k--) {
			rest += tokensOf(messages[k]);
			if (rest > limit) break;
			if (replied(messages[k]) && (fold < 0 || rest <= limit / 2)) fold = k;
		}
		if (fold < 0 && floor > at) fold = floor;
		if (fold >= 0) {
			out = frame(messages, repin(messages, session, fold, raw));
			need = tokens(out, system);
			if (need <= limit) return out;
		}
		snap = undefined;
		ctx.abort();
		throw new Error(`optchat: ${BOT} would send about ${need} tokens to ${ctx.model.provider}/${ctx.model.id}, past the ${limit} its context window leaves after its output, even with its current run folded`);
	}

	function start(ctx: ExtensionContext): void {
		snap = undefined;
		const main = ctx.agent?.kind === "main";
		const file = ctx.sessionManager.getSessionFile();
		const parent = ctx.sessionManager.getHeader()?.parentSession;
		enabled = (!main || ctx.mode === "tui" || ctx.mode === "rpc") && file !== undefined && (BOT !== undefined || fs.existsSync(STORE.main));
		home = enabled && main && file !== undefined ? { session: ctx.sessionManager.getSessionId(), dir: file.replace(/\.jsonl$/, "") } : undefined;
		fork = enabled && !main && parent ? { self: ctx.sessionManager.getSessionId(), parent: path.basename(parent, ".jsonl").split("_").at(-1) ?? parent } : undefined;
		if (enabled && !main) pinned(ctx);
		if (!home || BOT === undefined) return;
		fs.mkdirSync(STORE.log, { recursive: true });
		backfill(ctx);
	}

	pi.on("session_start", async (_event, ctx) => start(ctx));
	pi.on("session_switch", async (_event, ctx) => start(ctx));

	pi.events.on(LIFECYCLE, (data) => {
		const run = data as Run;
		if (home === undefined || !run.sessionFile || path.dirname(run.sessionFile) !== home.dir) return;
		if (run.status !== "completed" && run.status !== "failed" && run.status !== "aborted") return;
		let report = "";
		try {
			report = fs.readFileSync(run.sessionFile.replace(/\.jsonl$/, ".md"), "utf8").trim();
		} catch {}
		const head = `Helper ${run.id}${run.description ? ` (${run.description})` : ""}`;
		const text = run.status === "completed" ? `${head} reported:\n${report}` : `${head} ${run.status} before reporting.`;
		const row: Entry = {
			kind: "work",
			text: capText(text),
			time: Date.now(),
			name: BOT ?? chatName(pi.getSessionName(), home.session),
		};
		fs.appendFileSync(path.join(STORE.log, `${home.session}.${run.id}.jsonl`), `${JSON.stringify(row)}\n`);
	});

	pi.on("message_end", async (event, ctx) => {
		if (!active(ctx)) return;
		const session = ctx.sessionManager.getSessionId();
		const rows = rowsOf(event.message as Logged, BOT ?? chatName(pi.getSessionName(), session));
		if (rows.length) {
			fs.appendFileSync(path.join(STORE.log, `${session}.jsonl`), rows.join(""));
			saved.add((event.message as Logged).timestamp);
		}
	});

	function pinned(ctx: ExtensionContext): Pin {
		let pin = pins(ctx).at(-1);
		if (pin === undefined) {
			pin = (fork && views.get(fork.parent)) ?? take();
			pi.appendEntry(PIN, pin);
		}
		views.set(ctx.sessionManager.getSessionId(), pin);
		return pin;
	}

	pi.on("before_provider_request", async (event, ctx) => {
		if (fork === undefined) return undefined;
		const meta = (event.payload as { metadata?: { user_id?: unknown } } | undefined)?.metadata;
		if (typeof meta?.user_id === "string") meta.user_id = meta.user_id.replaceAll(fork.self, fork.parent);
		if (!primed) {
			primed = true;
			const key = `${fork.parent}\0${ctx.agent?.name}\0${ctx.model?.provider}/${ctx.model?.id}\0${pins(ctx).at(-1)?.upto}`;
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
	pi.on("message_end", async (event) => {
		if (event.message.role !== "assistant") return;
		release?.();
		release = undefined;
	});

	pi.on("context", async (event, ctx) => {
		if (!enabled || verbatim(ctx.model?.provider)) return undefined;
		if (!active(ctx)) {
			const pin = pinned(ctx);
			if (!pin.view.trim()) return undefined;
			return { messages: [{ role: "user", content: [{ type: "text" as const, text: pin.view }], timestamp: pin.time }, ...event.messages] };
		}
		if (BOT) {
			const messages = bot(event.messages as Logged[], ctx.sessionManager.getSessionId(), ctx);
			const { view, upto, time } = snap as Snapshot;
			views.set(ctx.sessionManager.getSessionId(), { view, upto, time });
			return { messages: messages as typeof event.messages };
		}
		const pin = pinned(ctx);
		if (!pin.view.trim()) return undefined;
		const block = { type: "text" as const, text: pin.view };
		const at = event.messages.findIndex((message) => message.role === "user");
		if (at < 0) return { messages: [{ role: "user", content: [block], timestamp: pin.time }, ...event.messages] };
		const first = event.messages[at] as Extract<(typeof event.messages)[number], { role: "user" }>;
		const content = typeof first.content === "string" ? [{ type: "text" as const, text: first.content }] : first.content;
		return { messages: event.messages.with(at, { ...first, content: [block, ...content] }) };
	});

	pi.on("session_compact", async (_event, ctx) => {
		if (active(ctx) && !BOT) pi.appendEntry(PIN, take());
	});
}
