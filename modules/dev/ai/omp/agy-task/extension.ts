import { createHash, randomUUID } from "node:crypto";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

export type PermissionMode = "ask" | "allow" | "reject";

export interface AgyTaskConfig {
	binary: string;
	geminiDir: string;
	account?: string;
	model?: string | null;
	timeoutSec: number;
	maxConcurrency: number;
	permissions: PermissionMode;
}

interface Params {
	prompt: string;
	cwd?: string;
	model?: string;
	timeout?: number;
	attachments?: string[];
}

type Json = Record<string, unknown>;
type Content = { type: "text"; text: string };
type Result = { content: Content[]; details: Json; isError?: boolean };
type Update = (partial: { content: Content[]; details: Json }) => void;
type Approval = "once" | "session" | "deny" | { grant: string; always: boolean };
interface Ui {
	approve?(prompt: { full: string; compact: string }): Promise<Approval>;
	confirm?(title: string, message: string): Promise<boolean>;
	select?(title: string, options: string[]): Promise<string | undefined>;
}

interface Tool {
	id: string;
	title: string;
	kind?: string;
	status: string;
	input?: unknown;
	paths: string[];
	diffs: string[];
}

interface Permission {
	title: string;
	kind?: string;
	decision: "allowed" | "rejected" | "cancelled";
}

const NAME = "agy_task";
const CANCEL_GRACE_MS = 5_000;
const KILL_GRACE_MS = 3_000;
const STARTUP_TIMEOUT_MS = 60_000;
const MAX_TIMEOUT_SEC = 4 * 60 * 60;
const UPDATE_INTERVAL_MS = 250;
const SLOT_POLL_MS = 200;
const MAX_RESULT_CHARS = 60_000;
const MAX_EMBED_BYTES = 256 * 1024;
const QUESTION_CALL = /^interaction_/;
const NOTICE = /(?:^|\n)[^\S\n]*(?:⚠\uFE0F?[^\S\n]*(?:API error \(attempt \d+\):)?|API error \(attempt \d+\):)[^\S\n]*([^\n]+)/g;
const QUOTA = /\bRESOURCE_EXHAUSTED\b|\bcode 429\b|\b429\b|\bquota (?:reached|exceeded|exhausted)\b|\brate.?limit/i;
const RESTRICTED =
	/\bPERMISSION_DENIED\b|\bcode 403\b|\b403\b|\b(?:account|access)\b[^\n]{0,40}\b(?:suspended|restricted|disabled|blocked)\b|\bsuspended\b/i;
const SIGNED_OUT = /not (?:logged|signed) in|unauthenticated|authentication required|\blogin required/i;
const DESCRIPTION =
	"Hand a whole, self-contained task to Google's Antigravity agent (its own model, tools and permission rules) " +
	"and get its final answer, the files it changed and the commands it ran. It works in `cwd` on its own: put " +
	"everything it needs in `prompt`. Use for delegating independent work; it cannot see this conversation.";

const PARAMETERS = {
	type: "object",
	additionalProperties: false,
	required: ["prompt"],
	properties: {
		prompt: { type: "string", description: "The complete task for the Antigravity agent." },
		cwd: { type: "string", description: "Working directory (default: this session's)." },
		model: { type: "string", description: "Antigravity model id (default: configured)." },
		timeout: { type: "number", description: "Seconds before the task is cancelled (default: configured)." },
		attachments: { type: "array", items: { type: "string" }, description: "Files to attach to the prompt." },
	},
};

class TaskError extends Error {
	constructor(
		message: string,
		readonly reason: "quota" | "restricted" | "signed-out" | "timeout" | "aborted" | "failed",
	) {
		super(message);
	}
}

function expand(file: string): string {
	return file === "~" ? os.homedir() : file.startsWith("~/") ? path.join(os.homedir(), file.slice(2)) : file;
}

export function loadConfig(file = process.env.AGY_TASK_CONFIG || path.join(import.meta.dir, "config.json")): AgyTaskConfig {
	const raw = JSON.parse(fs.readFileSync(file, "utf8")) as Partial<AgyTaskConfig>;
	const binary = process.env.AGY_TASK_BIN || raw.binary;
	if (typeof binary !== "string" || !binary) throw new Error(`${NAME}: ${file} names no agy binary`);
	if (typeof raw.geminiDir !== "string" || !raw.geminiDir) throw new Error(`${NAME}: ${file} names no account directory`);
	const permissions = raw.permissions ?? "ask";
	if (!["ask", "allow", "reject"].includes(permissions)) throw new Error(`${NAME}: permissions must be ask, allow or reject`);
	return {
		binary,
		geminiDir: expand(raw.geminiDir),
		account: raw.account,
		model: raw.model ?? null,
		timeoutSec: Math.max(1, Number(raw.timeoutSec ?? 1800)),
		maxConcurrency: Math.max(1, Math.floor(Number(raw.maxConcurrency ?? 2))),
		permissions,
	};
}

export function agyArgv(config: AgyTaskConfig): string[] {
	return [config.binary, "acp", "--gemini-dir", config.geminiDir];
}

function sleep(ms: number, signal?: AbortSignal): Promise<void> {
	return new Promise((resolve, reject) => {
		if (signal?.aborted) return reject(signal.reason);
		const timer = setTimeout(() => {
			signal?.removeEventListener("abort", onAbort);
			resolve();
		}, ms);
		const onAbort = () => {
			clearTimeout(timer);
			reject(signal?.reason);
		};
		signal?.addEventListener("abort", onAbort, { once: true });
	});
}

async function within<T>(operation: Promise<T>, ms: number): Promise<T | undefined> {
	let timer: ReturnType<typeof setTimeout> | undefined;
	try {
		return await Promise.race([operation, new Promise<undefined>(resolve => (timer = setTimeout(resolve, ms)))]);
	} finally {
		clearTimeout(timer);
	}
}

function alive(pid: number): boolean {
	try {
		process.kill(pid, 0);
		return true;
	} catch (error) {
		return (error as NodeJS.ErrnoException).code === "EPERM";
	}
}

export async function acquireSlot(dir: string, cap: number, signal: AbortSignal, onWait: () => void): Promise<() => void> {
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const mine = `${process.pid} ${randomUUID()}`;
	for (let waited = false; ; waited = true) {
		for (let index = 0; index < cap; index++) {
			const slot = path.join(dir, `slot-${index}`);
			try {
				fs.writeFileSync(slot, mine, { flag: "wx", mode: 0o600 });
				return () => {
					try {
						if (fs.readFileSync(slot, "utf8") === mine) fs.unlinkSync(slot);
					} catch {}
				};
			} catch (error) {
				if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
			}
			try {
				const owner = fs.readFileSync(slot, "utf8");
				const pid = Number(owner.split(" ")[0]);
				if (Number.isInteger(pid) && pid > 0 && !alive(pid) && fs.readFileSync(slot, "utf8") === owner) {
					fs.unlinkSync(slot);
					index--;
				}
			} catch {}
		}
		if (!waited) onWait();
		await sleep(SLOT_POLL_MS, signal);
	}
}

class Rpc {
	#next = 0;
	readonly #pending = new Map<number, { resolve(value: unknown): void; reject(error: Error): void; method: string }>();
	#closed: Error | undefined;

	constructor(
		private readonly write: (line: string) => void,
		private readonly onNotification: (method: string, params: Json) => void,
		private readonly onRequest: (method: string, params: Json) => Promise<unknown>,
	) {}

	async pump(stream: ReadableStream<Uint8Array>): Promise<void> {
		const decoder = new TextDecoder();
		let buffer = "";
		for await (const chunk of stream) {
			buffer += decoder.decode(chunk, { stream: true });
			for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
				const line = buffer.slice(0, end).trim();
				buffer = buffer.slice(end + 1);
				if (line) this.#receive(line);
			}
		}
	}

	request(method: string, params: Json): Promise<unknown> {
		if (this.#closed) return Promise.reject(this.#closed);
		const id = ++this.#next;
		return new Promise((resolve, reject) => {
			this.#pending.set(id, { resolve, reject, method });
			this.#send({ jsonrpc: "2.0", id, method, params });
		});
	}

	notify(method: string, params: Json): void {
		if (!this.#closed) this.#send({ jsonrpc: "2.0", method, params });
	}

	close(error: Error): void {
		this.#closed ??= error;
		for (const [id, pending] of this.#pending) {
			this.#pending.delete(id);
			pending.reject(error);
		}
	}

	#send(message: Json): void {
		try {
			this.write(`${JSON.stringify(message)}\n`);
		} catch (error) {
			this.close(error instanceof Error ? error : new Error(String(error)));
		}
	}

	#receive(line: string): void {
		let message: Json;
		try {
			message = JSON.parse(line);
		} catch {
			return;
		}
		const id = message.id;
		if (typeof message.method === "string") {
			const params = (message.params ?? {}) as Json;
			if (id === undefined || id === null) {
				this.onNotification(message.method, params);
				return;
			}
			this.onRequest(message.method, params).then(
				result => this.#send({ jsonrpc: "2.0", id, result: result ?? null }),
				error =>
					this.#send({
						jsonrpc: "2.0",
						id,
						error: { code: (error as { code?: number }).code ?? -32603, message: String((error as Error).message ?? error) },
					}),
			);
			return;
		}
		const pending = typeof id === "number" ? this.#pending.get(id) : undefined;
		if (!pending) return;
		this.#pending.delete(id as number);
		if (message.error) {
			const error = message.error as { code?: number; message?: string; data?: unknown };
			const detail = error.data === undefined ? "" : ` ${typeof error.data === "string" ? error.data : JSON.stringify(error.data)}`;
			pending.reject(Object.assign(new Error(`${pending.method}: ${error.message ?? "error"}${detail}`), { code: error.code }));
		} else pending.resolve(message.result);
	}
}

export function classify(text: string): TaskError["reason"] | undefined {
	if (QUOTA.test(text)) return "quota";
	if (RESTRICTED.test(text)) return "restricted";
	if (SIGNED_OUT.test(text)) return "signed-out";
	return undefined;
}

function noticeIn(text: string): { reason: "quota" | "restricted"; detail: string } | undefined {
	for (const match of text.matchAll(NOTICE)) {
		const detail = match[1]!.trim().replace(/\.+$/, "");
		const reason = classify(detail);
		if (reason === "quota" || reason === "restricted") return { reason, detail };
	}
	return undefined;
}

function failure(reason: TaskError["reason"], detail: string, config: AgyTaskConfig): TaskError {
	const who = config.account ? `account ${config.account}` : `account dir ${config.geminiDir}`;
	const tail = "No retry was made and no other account is used.";
	switch (reason) {
		case "quota":
			return new TaskError(`Antigravity quota exhausted (429) for ${who}: ${detail}. ${tail}`, reason);
		case "restricted":
			return new TaskError(`Antigravity access restricted (403) for ${who}: ${detail}. ${tail}`, reason);
		case "signed-out":
			return new TaskError(
				`Antigravity is not signed in for ${who} (${detail}). Sign in to that account with agy first; ${NAME} never logs in.`,
				reason,
			);
		default:
			return new TaskError(detail, reason);
	}
}

function oneLine(value: unknown, max: number): string {
	const text = (typeof value === "string" ? value : JSON.stringify(value) ?? "").replace(/\s+/g, " ").trim();
	return text.length > max ? `${text.slice(0, max - 1)}…` : text;
}

function commandOf(tool: Tool): string {
	const input = tool.input as Json | undefined;
	const command = input && (input.command ?? input.cmd ?? input.CommandLine ?? input.commandLine);
	if (Array.isArray(command)) return command.join(" ");
	return typeof command === "string" && command ? command : tool.title;
}

const MARKS: Record<string, string> = { pending: "…", in_progress: "…", completed: "✓", failed: "✗" };

class Run {
	readonly tools = new Map<string, Tool>();
	readonly permissions: Permission[] = [];
	plan: { content: string; status: string }[] = [];
	message = "";
	thought = "";
	stopReason: string | undefined;
	sessionId: string | undefined;
	model: string | undefined;
	#fatal: TaskError | undefined;
	#onFatal: ((error: TaskError) => void) | undefined;
	#lastUpdate = 0;
	#timer: ReturnType<typeof setTimeout> | undefined;
	readonly started = Date.now();

	constructor(
		readonly config: AgyTaskConfig,
		readonly ctx: ExtensionContext,
		readonly onUpdate: Update | undefined,
		readonly signal: AbortSignal,
	) {}

	fail(error: TaskError): void {
		if (this.#fatal) return;
		this.#fatal = error;
		this.#onFatal?.(error);
	}

	get fatal(): TaskError | undefined {
		return this.#fatal;
	}

	onFatal(handler: (error: TaskError) => void): void {
		this.#onFatal = handler;
		if (this.#fatal) handler(this.#fatal);
	}

	update(sessionId: unknown, update: Json): void {
		if (sessionId !== this.sessionId || this.signal.aborted) return;
		switch (update.sessionUpdate) {
			case "agent_message_chunk":
			case "agent_thought_chunk": {
				const content = update.content as Json | undefined;
				if (content?.type !== "text" || typeof content.text !== "string") return;
				if (update.sessionUpdate === "agent_message_chunk") {
					this.message += content.text;
					const notice = noticeIn(this.message);
					if (notice) this.fail(failure(notice.reason, notice.detail, this.config));
				} else this.thought += content.text;
				break;
			}
			case "tool_call":
			case "tool_call_update":
				this.track(update);
				break;
			case "plan":
				this.plan = ((update.entries as Json[] | undefined) ?? []).map(entry => ({
					content: String(entry.content ?? ""),
					status: String(entry.status ?? "pending"),
				}));
				break;
			default:
				return;
		}
		this.progress();
	}

	track(call: Json): Tool {
		const id = String(call.toolCallId ?? "");
		const previous = this.tools.get(id);
		const tool: Tool = previous ?? { id, title: "tool", status: "pending", paths: [], diffs: [] };
		if (typeof call.title === "string" && call.title) tool.title = call.title;
		if (typeof call.kind === "string") tool.kind = call.kind;
		if (typeof call.status === "string") tool.status = call.status;
		if (call.rawInput !== undefined && call.rawInput !== null) tool.input = call.rawInput;
		for (const location of (call.locations as Json[] | undefined) ?? [])
			if (typeof location.path === "string" && !tool.paths.includes(location.path)) tool.paths.push(location.path);
		for (const item of (call.content as Json[] | undefined) ?? [])
			if (item.type === "diff" && typeof item.path === "string" && !tool.diffs.includes(item.path)) tool.diffs.push(item.path);
		this.tools.set(id, tool);
		return tool;
	}

	files(): string[] {
		const files = new Set<string>();
		for (const tool of this.tools.values()) {
			if (tool.status === "failed") continue;
			for (const file of tool.diffs) files.add(file);
			if (tool.kind === "edit" || tool.kind === "delete" || tool.kind === "move") for (const file of tool.paths) files.add(file);
		}
		return [...files];
	}

	commands(): string[] {
		return [...this.tools.values()].filter(tool => tool.kind === "execute").map(tool => `${MARKS[tool.status] ?? "…"} ${oneLine(commandOf(tool), 200)}`);
	}

	header(): string {
		const seconds = ((Date.now() - this.started) / 1000).toFixed(1);
		return `Antigravity agent · ${this.model ?? "default model"} · ${this.config.account ?? "configured account"} · ${seconds}s`;
	}

	progressText(): string {
		const lines = [this.header()];
		if (this.plan.length > 0) {
			lines.push("Plan:");
			for (const entry of this.plan) lines.push(`${entry.status === "completed" ? "[x]" : entry.status === "in_progress" ? "[~]" : "[ ]"} ${entry.content}`);
		}
		const tools = [...this.tools.values()];
		if (tools.length > 0) {
			lines.push(`Tools (${tools.length}):`);
			for (const tool of tools.slice(-8)) {
				const target = tool.kind === "execute" ? commandOf(tool) : tool.paths[0] ?? tool.diffs[0] ?? "";
				lines.push(`${MARKS[tool.status] ?? "…"} ${tool.kind ?? "tool"}: ${oneLine(target && target !== tool.title ? `${tool.title} — ${target}` : tool.title, 160)}`);
			}
		}
		if (this.message) lines.push("", this.message.length > 1500 ? `…${this.message.slice(-1500)}` : this.message);
		else if (this.thought) lines.push("", `Thinking: …${oneLine(this.thought.slice(-400), 400)}`);
		return lines.join("\n");
	}

	details(): Json {
		return {
			account: this.config.account,
			model: this.model,
			sessionId: this.sessionId,
			stopReason: this.stopReason,
			durationMs: Date.now() - this.started,
			files: this.files(),
			commands: this.commands(),
			toolCalls: this.tools.size,
			plan: this.plan,
			permissions: this.permissions,
		};
	}

	progress(force = false): void {
		if (!this.onUpdate) return;
		const now = Date.now();
		if (!force && now - this.#lastUpdate < UPDATE_INTERVAL_MS) {
			this.#timer ??= setTimeout(() => {
				this.#timer = undefined;
				this.progress(true);
			}, UPDATE_INTERVAL_MS);
			return;
		}
		clearTimeout(this.#timer);
		this.#timer = undefined;
		this.#lastUpdate = now;
		try {
			this.onUpdate({ content: [{ type: "text", text: this.progressText() }], details: this.details() });
		} catch {}
	}

	stopProgress(): void {
		clearTimeout(this.#timer);
		this.#timer = undefined;
	}

	summary(): string {
		const files = this.files();
		const commands = this.commands();
		let message = this.message.trim() || "(the agent sent no final message)";
		if (message.length > MAX_RESULT_CHARS) message = `[earlier output truncated]\n${message.slice(-MAX_RESULT_CHARS)}`;
		const lines = [message, "", "---", `agy_task: ${this.stopReason ?? "ended"} · ${this.tools.size} tool calls · ${((Date.now() - this.started) / 1000).toFixed(1)}s · ${this.model ?? "default model"}`];
		lines.push(files.length ? `Files changed (${files.length}): ${files.slice(0, 50).join(", ")}${files.length > 50 ? ", …" : ""}` : "Files changed: none reported");
		if (commands.length) {
			lines.push(`Commands run (${commands.length}):`);
			for (const command of commands.slice(0, 30)) lines.push(`- ${command}`);
			if (commands.length > 30) lines.push(`- … ${commands.length - 30} more`);
		}
		const denied = this.permissions.filter(permission => permission.decision !== "allowed");
		if (denied.length) lines.push(`Permissions refused (${denied.length}): ${denied.map(permission => oneLine(permission.title, 80)).join("; ")}`);
		return lines.join("\n");
	}

	async permission(params: Json): Promise<Json> {
		const cancelled = { outcome: { outcome: "cancelled" } };
		const call = (params.toolCall ?? {}) as Json;
		const options = ((params.options as Json[] | undefined) ?? []).map(option => ({
			id: String(option.optionId),
			name: String(option.name ?? option.optionId),
			kind: String(option.kind ?? ""),
		}));
		if (params.sessionId !== this.sessionId || this.signal.aborted || this.fatal) return cancelled;
		const tool = this.track(call);
		const question = QUESTION_CALL.test(tool.id);
		const record = (decision: Permission["decision"]) => {
			this.permissions.push({ title: tool.title, kind: tool.kind, decision });
			this.progress();
		};
		const pick = (...kinds: string[]) => kinds.map(kind => options.find(option => option.kind === kind)).find(Boolean)?.id;
		const ui = (this.ctx.toolContext?.ui ?? this.ctx.ui) as unknown as Ui | undefined;
		const hasUI = this.ctx.toolContext?.hasUI ?? this.ctx.hasUI;
		let chosen: string | undefined;
		if (question) {
			if (this.config.permissions === "ask" && hasUI && ui?.select) {
				const answer = await ui.select(`Antigravity asks: ${tool.title}`, options.map(option => option.name)).catch(() => undefined);
				chosen = options.find(option => option.name === answer)?.id;
			}
		} else if (this.config.permissions === "allow") {
			chosen = pick("allow_once", "allow_always");
		} else if (this.config.permissions === "reject" || !hasUI || !ui) {
			chosen = pick("reject_once", "reject_always");
		} else {
			const input = tool.input === undefined ? "" : `\n${oneLine(tool.input, 2000)}`;
			const paths = tool.paths.length ? `\npaths: ${tool.paths.join(", ")}` : "";
			const full = `Antigravity agent (${this.config.account ?? "agy"}) wants to run: ${tool.title}${tool.kind ? ` [${tool.kind}]` : ""}${input}${paths}`;
			let allowed = false;
			try {
				if (ui.approve) allowed = (await ui.approve({ full, compact: oneLine(full, 160) })) !== "deny";
				else if (ui.confirm) allowed = await ui.confirm("Antigravity permission", full);
			} catch {}
			chosen = allowed ? pick("allow_once", "allow_always") : pick("reject_once", "reject_always");
		}
		if (this.signal.aborted || this.fatal || chosen === undefined) {
			record("cancelled");
			return cancelled;
		}
		const kind = options.find(option => option.id === chosen)?.kind ?? "";
		record(kind.startsWith("allow") ? "allowed" : "rejected");
		return { outcome: { outcome: "selected", optionId: chosen } };
	}
}

function attachmentBlock(file: string, cwd: string, capabilities: Json): Json {
	const absolute = path.resolve(cwd, expand(file));
	const stat = fs.statSync(absolute);
	if (!stat.isFile()) throw new TaskError(`${NAME}: attachment ${file} is not a file`, "failed");
	const uri = `file://${absolute}`;
	const mime = Bun.file(absolute).type.split(";")[0] ?? "application/octet-stream";
	if (stat.size <= MAX_EMBED_BYTES) {
		if (mime.startsWith("image/") && capabilities.image === true) {
			return { type: "image", mimeType: mime, data: fs.readFileSync(absolute).toString("base64"), uri };
		}
		const bytes = fs.readFileSync(absolute);
		if (capabilities.embeddedContext === true && !bytes.includes(0)) {
			return { type: "resource", resource: { uri, mimeType: mime, text: bytes.toString("utf8") } };
		}
	}
	return { type: "resource_link", uri, name: path.basename(absolute), mimeType: mime, size: stat.size };
}

function modelValues(response: unknown): string[] | undefined {
	const options = (response as { configOptions?: Json[] } | undefined)?.configOptions;
	const model = options?.find(option => option.id === "model");
	return model?.type === "select" && Array.isArray(model.options) ? (model.options as Json[]).map(choice => String(choice.value)) : undefined;
}

function currentModel(response: unknown): string | undefined {
	const options = (response as { configOptions?: Json[] } | undefined)?.configOptions;
	const value = options?.find(option => option.id === "model")?.currentValue;
	return typeof value === "string" ? value : undefined;
}

async function runTask(config: AgyTaskConfig, params: Params, ctx: ExtensionContext, signal: AbortSignal, onUpdate: Update | undefined): Promise<Run> {
	const cwd = path.resolve(ctx.cwd, expand(params.cwd ?? ctx.cwd));
	if (!fs.statSync(cwd, { throwIfNoEntry: false })?.isDirectory()) throw new TaskError(`${NAME}: cwd ${cwd} is not a directory`, "failed");
	const run = new Run(config, ctx, onUpdate, signal);
	const argv = agyArgv(config);
	const child = Bun.spawn(argv, {
		cwd,
		stdin: "pipe",
		stdout: "pipe",
		stderr: "pipe",
		env: { ...process.env, SSH_TTY: "omp-agy-file-auth", AGY_CLI_DISABLE_AUTO_UPDATE: "1" },
	});
	let stderr = "";
	const drainStderr = (async () => {
		const decoder = new TextDecoder();
		for await (const chunk of child.stderr) stderr = (stderr + decoder.decode(chunk, { stream: true })).slice(-8_000);
	})().catch(() => undefined);
	const exitedEarly = child.exited.then(code => {
		const detail = stderr.trim().split("\n").slice(-5).join(" | ");
		const reason = classify(detail);
		return reason ? failure(reason, detail, config) : new TaskError(`agy exited with code ${code}${detail ? `: ${detail}` : ""}`, "failed");
	});
	const rpc = new Rpc(
		line => {
			child.stdin.write(line);
			child.stdin.flush();
		},
		(method, update) => {
			if (method === "session/update") run.update(update.sessionId, (update.update ?? {}) as Json);
		},
		async (method, request) => {
			if (method === "session/request_permission") return run.permission(request);
			throw Object.assign(new Error(`${method} is not offered by ${NAME}`), { code: -32601 });
		},
	);
	void rpc.pump(child.stdout).catch(() => undefined).finally(() => void exitedEarly.then(error => rpc.close(error)));
	const abortWith = Promise.withResolvers<never>();
	abortWith.promise.catch(() => undefined);
	run.onFatal(error => abortWith.reject(error));
	const onAbort = () => run.fail(signal.reason instanceof TaskError ? signal.reason : new TaskError("aborted", "aborted"));
	signal.addEventListener("abort", onAbort, { once: true });
	if (signal.aborted) onAbort();
	const exited = exitedEarly.then(error => Promise.reject(error));
	exited.catch(() => undefined);
	const race = async <T>(operation: Promise<T>, ms?: number): Promise<T> => {
		let timer: ReturnType<typeof setTimeout> | undefined;
		const startup = new Promise<never>((_, reject) => {
			if (ms) timer = setTimeout(() => reject(new TaskError("agy did not answer during startup", "failed")), ms);
		});
		try {
			return await Promise.race([operation, abortWith.promise, exited, startup]);
		} finally {
			clearTimeout(timer);
		}
	};
	const describe = (error: unknown): TaskError => {
		if (error instanceof TaskError) return error;
		const text = String((error as Error)?.message ?? error);
		const reason = classify(text);
		return reason ? failure(reason, text, config) : new TaskError(`Antigravity agent failed: ${text}`, "failed");
	};
	try {
		const init = (await race(
			rpc.request("initialize", {
				protocolVersion: 1,
				clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false },
				clientInfo: { name: "omp-agy-task", title: "omp agy_task", version: "1" },
			}),
			STARTUP_TIMEOUT_MS,
		)) as Json;
		const capabilities = ((init?.agentCapabilities as Json | undefined)?.promptCapabilities ?? {}) as Json;
		const blocks: Json[] = [{ type: "text", text: params.prompt }];
		for (const file of params.attachments ?? []) blocks.push(attachmentBlock(file, cwd, capabilities));
		const session = (await race(rpc.request("session/new", { cwd, mcpServers: [] }), STARTUP_TIMEOUT_MS)) as Json;
		run.sessionId = String(session.sessionId);
		run.model = currentModel(session);
		const wanted = params.model ?? config.model ?? undefined;
		if (wanted) {
			const offered = modelValues(session);
			const value = !offered || offered.includes(wanted) ? wanted : offered.find(candidate => candidate.startsWith(`${wanted}-`));
			if (!value) throw new TaskError(`Antigravity offers no model ${wanted}; it offers: ${offered!.join(", ")}`, "failed");
			await race(rpc.request("session/set_config_option", { sessionId: run.sessionId, configId: "model", value }), STARTUP_TIMEOUT_MS);
			run.model = value;
		}
		run.progress(true);
		const prompt = rpc.request("session/prompt", { sessionId: run.sessionId, prompt: blocks });
		prompt.catch(() => undefined);
		try {
			const response = (await race(prompt)) as Json;
			run.stopReason = String(response?.stopReason ?? "end_turn");
		} catch (error) {
			const ended = describe(error);
			if (run.sessionId && child.exitCode === null) {
				rpc.notify("session/cancel", { sessionId: run.sessionId });
				await within(Promise.race([prompt.catch(() => undefined), child.exited]), CANCEL_GRACE_MS);
			}
			throw ended;
		}
		const notice = noticeIn(run.message);
		if (notice) throw failure(notice.reason, notice.detail, config);
		if (run.stopReason === "refusal") throw new TaskError(`Antigravity refused the task.\n\n${run.summary()}`, "failed");
		if (run.stopReason === "cancelled") throw new TaskError("Antigravity cancelled the task", "aborted");
		return run;
	} catch (error) {
		const ended = describe(error);
		if (!(ended.reason === "quota" || ended.reason === "restricted" || ended.reason === "signed-out") && run.tools.size + run.message.length > 0)
			ended.message += `\n\nPartial progress before it ended:\n${run.summary()}`;
		throw ended;
	} finally {
		run.stopProgress();
		signal.removeEventListener("abort", onAbort);
		if (child.exitCode === null) {
			child.kill("SIGTERM");
			if ((await within(child.exited, KILL_GRACE_MS)) === undefined) child.kill("SIGKILL");
		}
		await child.exited;
		rpc.close(new TaskError("agy stopped", "failed"));
		await drainStderr;
	}
}

export function registerAgyTask(pi: ExtensionAPI, config: AgyTaskConfig): void {
	const slots = path.join(
		process.env.XDG_RUNTIME_DIR || os.tmpdir(),
		"omp-agy-task",
		createHash("sha256").update(config.geminiDir).digest("hex").slice(0, 16),
	);
	pi.registerTool({
		name: NAME,
		label: "Antigravity task",
		description: DESCRIPTION,
		loadMode: "essential",
		approval: "exec",
		parameters: PARAMETERS as never,
		async execute(_toolCallId, input, outer, onUpdate, ctx) {
			const params = input as unknown as Params;
			if (typeof params?.prompt !== "string" || !params.prompt.trim()) {
				return { content: [{ type: "text", text: `${NAME}: prompt is required` }], details: {}, isError: true };
			}
			const timeoutSec = Math.min(MAX_TIMEOUT_SEC, Math.max(1, Number(params.timeout ?? config.timeoutSec) || config.timeoutSec));
			const controller = new AbortController();
			const onOuter = () => controller.abort(new TaskError("aborted by omp; the Antigravity agent was cancelled", "aborted"));
			outer?.addEventListener("abort", onOuter, { once: true });
			if (outer?.aborted) onOuter();
			const update = onUpdate as Update | undefined;
			let release: (() => void) | undefined;
			let timer: ReturnType<typeof setTimeout> | undefined;
			try {
				release = await acquireSlot(slots, config.maxConcurrency, controller.signal, () =>
					update?.({ content: [{ type: "text", text: `Waiting for one of ${config.maxConcurrency} Antigravity slots…` }], details: {} }),
				);
				timer = setTimeout(() => controller.abort(new TaskError(`Antigravity task timed out after ${timeoutSec}s and was cancelled`, "timeout")), timeoutSec * 1000);
				const run = await runTask(config, params, ctx, controller.signal, update);
				return { content: [{ type: "text", text: run.summary() }], details: run.details() };
			} catch (error) {
				const failed = error instanceof TaskError ? error : new TaskError(String((error as Error)?.message ?? error), "failed");
				return { content: [{ type: "text", text: failed.message }], details: { error: failed.reason }, isError: true };
			} finally {
				clearTimeout(timer);
				outer?.removeEventListener("abort", onOuter);
				release?.();
			}
		},
	});
}

export default function agyTask(pi: ExtensionAPI): void {
	pi.setLabel?.("Antigravity subagent");
	registerAgyTask(pi, loadConfig());
}
