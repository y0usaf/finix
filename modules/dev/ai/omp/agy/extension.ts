import * as fs from "node:fs";
import * as net from "node:net";
import * as os from "node:os";
import * as path from "node:path";
import { Database } from "bun:sqlite";
import type { AssistantMessage, Context, Message, Model, SimpleStreamOptions, Tool, ToolCall, ToolResultMessage } from "@oh-my-pi/pi-ai";
import { create, finalize, Flag, ProviderHttpError } from "@oh-my-pi/pi-ai/error";
import { kCursorExecResolved } from "@oh-my-pi/pi-ai/utils/block-symbols";
import { AssistantMessageEventStream } from "@oh-my-pi/pi-ai/utils/event-stream";
import { normalizeSchemaForMCP, toolWireSchema } from "@oh-my-pi/pi-ai/utils/schema";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";
import type { Socket, UnixSocketListener } from "bun";

export const PROVIDER = "agy";
export const API = "agy-native";
const ROUTER_PROVIDER = "antigravity-acp";
const PAYLOAD = "antigravityAgent";
const SIGN_IN = "auth-router login antigravity-acp agy2";
const STARTUP_MS = 60_000;
const CANCEL_MS = 5_000;
const ROUTER_MS = 10_000;
const COOL_MS = 60_000;
const MCP_PROTOCOL = "2025-06-18";
const MAX_FRAME = 32 * 1024 * 1024;
const EFFORTS = ["low", "medium", "high", "xhigh"];
const NATIVE_ONLY =
	"Antigravity CLI only runs Google's own agent for a session's own turns, with omp's tools over MCP on auth-router antigravity-acp instances; omp never drives agy as a model (Antigravity Additional Terms §6). Use another provider's model for subagents and side requests.";
const STRIPPED_ENV =
	/^(GEMINI_API_KEY|GEMINI_HOME|GOOGLE_\w+|GCLOUD_PROJECT|CLOUDSDK_CORE_PROJECT|AGY_ACP_\w+|ANTIGRAVITY_HARNESS_PATH|BROWSER|PYTHONUNBUFFERED|ELECTRON_RUN_AS_NODE|CHROME_CRASHPAD_PIPE_NAME)$/i;
const CA_BUNDLES = ["/etc/ssl/certs/ca-bundle.crt", "/etc/ssl/certs/ca-certificates.crt", "/etc/ssl/cert.pem"];
export const FINAL_NOTICE = /^\s*⚠\uFE0F?[^\S\n]*([^\n]+?)\s*$/;
export const RETRY_NOTICE = /(?:^|\n)[^\S\n]*(?:⚠\uFE0F?[^\S\n]*)?API error \(attempt \d+\):[^\S\n]*([^\n]+)/;
const TRAILING_WARNING = /(?<=^|\n)[^\S\n]*⚠[^\n]*\s*$/;
const QUOTA_EXHAUSTED = /\bRESOURCE_EXHAUSTED\b|\bcode 429\b|\b[Qq]uota reached\b/;
const ACCOUNT_DISABLED =
	/service has been disabled in this account|violation of Terms of Service|antigravity\.google\.com\/appeal/i;
const DISABLED_COOL_MS = 24 * 3600 * 1000;
const ONE_TURN_MS = 1;
const LOCKED = 75;
const GUARD_REFUSED = 77;
const DIR_NAME = /^[A-Za-z0-9_-]+$/;
export const MCP_NAME = "omp";
export const MCP_TOOLS = ["zoom", "board_read", "board_post", "board_claim", "board_release", "session_history"];
export const DEFAULT_HANDOFF_TOKEN_CAP = 16_000;
const HANDOFF_BYTE_CAP = 64_000;
const HANDOFF_TOOL_RESULT_MAX_CHARS = 1_200;
const HANDOFF_TOOL_ARGS_MAX_CHARS = 240;
const SESSION_HISTORY_TOOL: McpTool = {
	name: "session_history",
	description: "Read earlier entries from this OMP session that were omitted or truncated in a provider context handoff. Paginate with afterPosition, or fetch a single entry with entryId and textOffset.",
	inputSchema: {
		type: "object",
		properties: {
			afterPosition: { type: "integer", description: "Return entries strictly after this 1-based position (default 0)." },
			limit: { type: "integer", description: "Maximum entries to return (1-50, default 20)." },
			maxCharsPerItem: { type: "integer", description: "Maximum characters per entry text (100-16000, default 4000)." },
			entryId: { type: "string", description: "Read a single historical entry by its entry ID." },
			textOffset: { type: "integer", description: "Character offset when reading a single entry by entryId (default 0)." },
		},
		additionalProperties: false,
	},
};
const ARCHIVE_TEXT = 1200;
const VERBATIM = "ompVerbatimProviders";
const SESSION_ENTRY = "agy-session";
const RESTARTED = "[agy's context restarted: Antigravity could not resume its earlier conversation, so this turn starts a fresh one.]\n\n";

type Json = Record<string, unknown>;
type McpContent = { type: "text"; text: string } | { type: "image"; data: string; mimeType: string };
interface McpTool {
	name: string;
	description: string;
	inputSchema: Json;
}
interface McpOutput {
	content: McpContent[];
	isError?: boolean;
}
interface AgyPayload {
	type: typeof PAYLOAD;
	sessionId: string;
	turn: number;
	instance?: string;
}
interface Instance {
	id: string;
	login: string;
	acpDir: string;
}
type Selection =
	| { status: "ready"; instance: Instance }
	| { status: "held"; retryAfterMs?: number }
	| { status: "disabled"; login: string; retryAfterMs?: number }
	| { status: "none"; detail: string };
interface ExecHandlers {
	mcp(call: Json): Promise<ToolResultMessage>;
}
type Options = SimpleStreamOptions & {
	cwd?: string;
	prewarm?: boolean;
	loadCursorExecHandlers?: () => Promise<ExecHandlers>;
	cursorOnToolResult?: (result: ToolResultMessage) => Promise<ToolResultMessage | undefined> | ToolResultMessage | undefined;
	providerSessionState?: Map<string, { close(): void }>;
};
interface SessionInfo {
	kind: "main" | "sub";
	cwd?: string;
	ui?: ExtensionContext["ui"];
	entries?: () => readonly unknown[];
	branch?: () => readonly unknown[];
	mark?: (data: SessionMark) => void;
}
export type HandoffStrategy = "full_thread_summary" | "delta_since_target_last_seen";
export interface HistoricalMessage {
	role: "user" | "assistant";
	text: string;
	entryId: string;
	position: number;
	kind: "user_message" | "assistant_message" | "tool_result" | "compaction" | "branch_summary" | "custom_message";
	provider?: string;
	model?: string;
	status?: string;
}
export interface HandoffPlan {
	strategy: HandoffStrategy;
	text: string;
	deliveredCount: number;
	omittedCount: number;
	omittedEntryIds: string[];
	throughEntryId?: string;
}
export interface SessionMark {
	instance: string;
	sessionId: string;
	turn: number;
	lastSeenEntryId?: string;
	handoff?: {
		strategy: HandoffStrategy;
		throughEntryId?: string;
		deliveredCount: number;
		omittedCount: number;
	};
}

const sessions = new Map<string, SessionInfo>();
const typed = new Map<string, Map<number, unknown>>();

const isJson = (value: unknown): value is Json => typeof value === "object" && value !== null && !Array.isArray(value);
const text = (value: unknown): string => (typeof value === "string" ? value.trim() : "");
const positive = (value: unknown): number | undefined =>
	typeof value === "number" && Number.isFinite(value) && value > 0 ? value : undefined;
const errorText = (error: unknown): string => (error instanceof Error ? error.message : String(error));

export function unavailable(detail: string, retryAfterMs = COOL_MS): ProviderHttpError {
	const wait = Math.max(1, Math.ceil(retryAfterMs));
	return new ProviderHttpError(`Antigravity CLI usage limit reached: ${detail} retry-after-ms=${wait}`, 429, {
		code: "RESOURCE_EXHAUSTED",
		headers: new Headers({ "retry-after-ms": String(wait) }),
	});
}

class LocalAgyError extends Error {
	readonly errorId = create(Flag.Safeguard);
}

function noInstance(detail: string, signIn = false): LocalAgyError {
	return new LocalAgyError(`Antigravity unavailable: ${detail}${signIn ? `; sign in with: ${SIGN_IN}` : ""}`);
}

class SafeguardError extends LocalAgyError {
	constructor(readonly reason: string) {
		super(`Antigravity safeguard: ${reason}`);
	}
}

function rateLimited(detail: string): ProviderHttpError {
	return new ProviderHttpError(`Antigravity CLI rate limited: ${detail}`, 429, { code: "RESOURCE_EXHAUSTED" });
}

function held(retryAfterMs: number | undefined): ProviderHttpError {
	const left = retryAfterMs && retryAfterMs > 0 ? ` for ${Math.ceil(retryAfterMs / 1000)}s` : "";
	return unavailable(`auth-router holds every ${ROUTER_PROVIDER} account${left}; this turn goes to the next model and the next turn asks auth-router again`, ONE_TURN_MS);
}

export function noticeError(body: string, notice: RegExp): Error | undefined {
	const detail = notice.exec(body)?.[1]?.trim();
	if (!detail) return undefined;
	if (ACCOUNT_DISABLED.test(detail)) return new ProviderHttpError(`Antigravity CLI account disabled: ${detail}`, 403, { code: "PERMISSION_DENIED" });
	return QUOTA_EXHAUSTED.test(detail) ? rateLimited(detail) : undefined;
}

function retryHint(message: string): number | undefined {
	const ms = /retry-after-ms=(\d+)/.exec(message);
	if (ms) return Number(ms[1]);
	const reset = /Resets? in (?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?/i.exec(message);
	if (!reset || !(reset[1] || reset[2] || reset[3])) return undefined;
	return ((Number(reset[1] ?? 0) * 60 + Number(reset[2] ?? 0)) * 60 + Number(reset[3] ?? 0)) * 1000;
}

function routerSocket(): string | undefined {
	if (process.env.AUTH_ROUTER_SOCKET) return process.env.AUTH_ROUTER_SOCKET;
	const fallback = process.env.XDG_RUNTIME_DIR && path.join(process.env.XDG_RUNTIME_DIR, "auth-router.sock");
	return fallback && fs.existsSync(fallback) ? fallback : undefined;
}

export function accounts(env: Record<string, string | undefined> = process.env): string[] {
	return (env.PI_AGY_ACCOUNTS ?? "").split(",").map(name => name.trim()).filter(Boolean);
}

export function botDir(login: string, acpDir: string, env: Record<string, string | undefined> = process.env): string {
	const listed = (env.PI_AGY_DIRS ?? "").split(",").map(entry => entry.trim()).filter(Boolean);
	if (listed.length === 0) return acpDir;
	const own = listed.find(entry => entry.startsWith(`${login}:`))?.slice(login.length + 1) ?? "";
	if (!DIR_NAME.test(own)) throw noInstance(`PI_AGY_DIRS names no agy dir for ${login}`);
	return path.join(env.HOME ? path.join(env.HOME, ".local", "share", "omp", "antigravity-acp") : path.dirname(acpDir), own);
}

const reported = new Set<string>();

export function accountDisabled(login: string, detail: string, ui?: ExtensionContext["ui"], ompSession = ""): string {
	const line = `agy: Google account ${login} is DISABLED (${detail}). auth-router holds it for 24h; bots do not move to another Google account, and every turn goes to the next model until the hold ends or is forgotten. Stop and report to y0usaf.`;
	if (reported.has(login)) return line;
	reported.add(login);
	process.stderr.write(`${line}\n`);
	try {
		ui?.notify(line, "error");
	} catch {}
	const dir = process.env.OPTCHAT_DIR;
	const name = bot();
	if (dir && name && ompSession) {
		try {
			fs.mkdirSync(path.join(dir, "log"), { recursive: true });
			fs.appendFileSync(path.join(dir, "log", `${ompSession}.agy.jsonl`), `${JSON.stringify({ kind: "work", text: line, time: Date.now(), name })}\n`);
		} catch {}
	}
	return line;
}

export function workDir(env: Record<string, string | undefined> = process.env): string | undefined {
	const name = bot();
	return env.PI_AGY_WORK === "1" && name && env.HOME ? path.join(env.HOME, ".local", "share", "omp", "antigravity-acp", "work", name) : undefined;
}

async function guardReason(stderr: ReadableStream<Uint8Array>): Promise<string | undefined> {
	const decoder = new TextDecoder();
	let tail = "";
	for await (const chunk of stderr) tail = (tail + decoder.decode(chunk, { stream: true })).slice(-4096);
	return /^agy-guard: refused: (.+)$/m.exec(tail)?.[1];
}

async function workspaceProblem(cwd: string): Promise<string | undefined> {
	const binary = findAgy();
	if (!binary) return "agy is not installed";
	const child = Bun.spawn([binary, "--check", "--cwd", cwd], { cwd, stdin: "ignore", stdout: "ignore", stderr: "pipe", env: await agyEnv() });
	const [code, reason] = await Promise.all([child.exited, guardReason(child.stderr)]);
	return code === 0 ? undefined : reason || `agy-guard --check exited with code ${code}`;
}

export async function agyCwd(cwd: string): Promise<string> {
	if (!bot()) return cwd;
	const problem = await workspaceProblem(cwd);
	if (!problem) return cwd;
	const work = workDir();
	if (!work) throw new SafeguardError(`${bot()}'s working dir cannot host agy (${problem}) and agy work dirs are off`);
	const again = await workspaceProblem(work);
	if (again) throw new SafeguardError(`${bot()}'s agy work dir ${work} cannot host agy either (${again})`);
	return work;
}

const bot = (): string => process.env.OMP_BOT_NAME?.trim() ?? "";

export function mcpServers(socket: string | undefined, relay = process.env.PI_AGY_MCP_RELAY): Json[] {
	return relay && socket ? [{ name: MCP_NAME, command: relay, args: [socket], env: [] }] : [];
}

const BRIDGE_SOCKET = /^\/[^\0\n]*\/agy-omp-[\w-]+\/mcp\.sock$/;

function ompServer(entry: unknown): boolean {
	return (
		isJson(entry) &&
		Object.keys(entry).sort().join() === "args,command,env,name" &&
		entry.name === MCP_NAME &&
		entry.command === process.env.PI_AGY_MCP_RELAY &&
		Array.isArray(entry.args) &&
		entry.args.length === 1 &&
		BRIDGE_SOCKET.test(String(entry.args[0])) &&
		Array.isArray(entry.env) &&
		entry.env.length === 0
	);
}

function routerCall(socketPath: string, request: Json, signal?: AbortSignal): Promise<unknown> {
	const { promise, resolve, reject } = Promise.withResolvers<unknown>();
	const tcp = /^tcp:\/\/(.+):(\d+)$/.exec(socketPath);
	const socket = tcp ? net.createConnection(Number(tcp[2]), tcp[1]) : net.createConnection(socketPath);
	let buffer = "";
	const finish = (error: unknown, value?: unknown) => {
		clearTimeout(timer);
		signal?.removeEventListener("abort", onAbort);
		socket.destroy();
		if (error) reject(error);
		else resolve(value);
	};
	const onAbort = () => finish(signal?.reason ?? new Error("auth-router request aborted"));
	const timer = setTimeout(() => finish(new Error("auth-router did not reply in time")), ROUTER_MS);
	signal?.addEventListener("abort", onAbort, { once: true });
	socket.setEncoding("utf8");
	socket.on("connect", () => socket.write(`${JSON.stringify(request)}\n`));
	socket.on("data", chunk => {
		buffer += chunk;
		const end = buffer.indexOf("\n");
		if (end < 0) return;
		try {
			finish(undefined, JSON.parse(buffer.slice(0, end)));
		} catch (error) {
			finish(error);
		}
	});
	socket.on("error", error => finish(error));
	socket.on("close", () => finish(new Error("auth-router closed the connection without a reply")));
	if (signal?.aborted) onAbort();
	return promise;
}

export function parseSelection(reply: unknown): Selection {
	if (!isJson(reply)) return { status: "none", detail: "auth-router sent no reply" };
	const login = text(reply.login) || text(reply.login_id);
	const hostDir = text(reply.acp_dir);
	const guestRoot = process.env.AUTH_ROUTER_ACP_DIR;
	const acpDir = hostDir && guestRoot ? path.join(guestRoot, path.basename(hostDir)) : hostDir;
	if (reply.ok === true && login && acpDir) {
		const id = text(reply.id) || text(reply.credential_id) || `${ROUTER_PROVIDER}:${login}`;
		return { status: "ready", instance: { id, login, acpDir } };
	}
	const seconds = positive(reply.retry_s) ?? positive(reply.retry);
	const retryAfterMs =
		positive(reply.retry_after_ms) ?? positive(reply.wait_ms) ?? positive(reply.retry_ms) ?? (seconds && seconds * 1000);
	if (reply.reason === "disabled") return { status: "disabled", login: text(reply.held_id).replace(`${ROUTER_PROVIDER}:`, ""), retryAfterMs };
	if (retryAfterMs !== undefined || reply.http_status === 429 || reply.status === 429) return { status: "held", retryAfterMs };
	return {
		status: "none",
		detail: text(reply.error) || (reply.ok === true ? "none signed in" : "auth-router refused the request"),
	};
}

async function coolInstance(socket: string, instance: Instance, model: string, durationMs: number, disabled = false): Promise<void> {
	const duration = String(Math.max(1, Math.ceil(durationMs)));
	try {
		const reply = await routerCall(socket, { v: 1, op: "cool", id: instance.id, model, status: 429, duration, ...(disabled ? { reason: "disabled" } : {}) });
		if (!isJson(reply) || reply.ok !== true) throw new Error(isJson(reply) ? text(reply.error) : "no reply");
	} catch (error) {
		process.stderr.write(`agy: auth-router could not cool ${instance.id}: ${errorText(error)}\n`);
	}
}

function findAgy(): string | undefined {
	for (const candidate of [process.env.AGY_BIN, process.env.PI_AGY_PATH, "agy"]) {
		const found = candidate && (candidate.includes("/") ? candidate : Bun.which(candidate, { PATH: process.env.PATH ?? "" }));
		if (found) return found;
	}
	return undefined;
}

export async function agyEnv(base: Record<string, string | undefined> = Bun.env): Promise<Record<string, string>> {
	const env: Record<string, string> = {};
	for (const [key, value] of Object.entries(base)) if (value !== undefined && !STRIPPED_ENV.test(key)) env[key] = value;
	if (base.SSL_CERT_FILE === undefined && base.SSL_CERT_DIR === undefined) {
		for (const file of [base.NIX_SSL_CERT_FILE, ...CA_BUNDLES]) {
			if (file?.startsWith("/") && (await Bun.file(file).exists())) {
				env.SSL_CERT_FILE = file;
				break;
			}
		}
	}
	return { ...env, SSH_TTY: "agy-acp-file-auth", AGY_CLI_DISABLE_AUTO_UPDATE: "1" };
}

function withTimeout<T>(operation: Promise<T>, ms: number, message: string): Promise<T> {
	let timer: ReturnType<typeof setTimeout> | undefined;
	const timeout = new Promise<never>((_, reject) => {
		timer = setTimeout(() => reject(new Error(message)), ms);
	});
	return Promise.race([operation, timeout]).finally(() => clearTimeout(timer));
}

const ACP_SHAPES: Record<string, string[]> = {
	initialize: ["protocolVersion", "clientCapabilities", "clientInfo"],
	authenticate: ["methodId"],
	"session/new": ["cwd", "mcpServers"],
	"session/load": ["sessionId", "cwd", "mcpServers"],
	"session/prompt": ["sessionId", "prompt"],
	"session/cancel": ["sessionId"],
	"session/set_config_option": ["sessionId", "configId", "value"],
};

function underscoreKey(value: unknown): string | undefined {
	for (const [key, item] of Array.isArray(value) ? value.entries() : isJson(value) ? Object.entries(value) : []) {
		const found = typeof key === "string" && key.startsWith("_") ? key : underscoreKey(item);
		if (found) return found;
	}
	return undefined;
}

export function assertStockAcp(method: string, params: Json): void {
	const shape = ACP_SHAPES[method];
	const problem = !shape
		? "method"
		: (Object.keys(params).find(key => !shape.includes(key)) ??
			underscoreKey(params) ??
			((method === "session/new" || method === "session/load") && !(Array.isArray(params.mcpServers) && params.mcpServers.length <= 1 && params.mcpServers.every(ompServer)) ? "mcpServers" : undefined) ??
			(method === "session/set_config_option" && !["model", "thought_level"].includes(String(params.configId)) ? "configId" : undefined) ??
			(method === "session/prompt" && !(Array.isArray(params.prompt) && params.prompt.every(block => isJson(block) && (block.type === "text" || block.type === "image"))) ? "prompt" : undefined));
	if (problem) throw new SafeguardError(`${method} carries a non-stock ${problem}`);
}

type Ask = Pick<ExtensionContext["ui"], "select">;

export async function askPermission(params: Json, ui: Ask | undefined): Promise<Json> {
	const options = Array.isArray(params.options) ? params.options.filter(isJson) : [];
	const reject = options.find(option => option.kind === "reject_once" && typeof option.optionId === "string");
	const refused = reject ? { outcome: { outcome: "selected", optionId: reject.optionId } } : { outcome: { outcome: "cancelled" } };
	if (!ui) return refused;
	const call = isJson(params.toolCall) ? params.toolCall : {};
	const labels = options.flatMap(option => (typeof option.name === "string" && typeof option.optionId === "string" ? [option.name] : []));
	const picked = await ui.select(`agy asks to run: ${text(call.title) || text(call.kind) || "a tool"}`, labels).catch(() => undefined);
	const chosen = options.find(option => option.name === picked && typeof option.optionId === "string");
	return chosen ? { outcome: { outcome: "selected", optionId: chosen.optionId } } : refused;
}

class Rpc {
	#next = 1;
	#pending = new Map<number, PromiseWithResolvers<unknown>>();
	#write: (line: string) => void;
	#done = false;

	constructor(
		write: (line: string) => void,
		lines: AsyncIterable<string>,
		readonly onNotify: (method: string, params: Json) => void,
		readonly onRequest: (method: string, params: Json) => Promise<Json | undefined>,
		readonly onClose: () => Promise<Error>,
	) {
		this.#write = write;
		void this.#read(lines);
	}

	async request<T = Json>(method: string, params: Json): Promise<T> {
		assertStockAcp(method, params);
		if (this.#done) throw await this.onClose();
		const id = this.#next++;
		const pending = Promise.withResolvers<unknown>();
		this.#pending.set(id, pending);
		this.#write(JSON.stringify({ jsonrpc: "2.0", id, method, params }));
		return pending.promise as Promise<T>;
	}

	notify(method: string, params: Json): void {
		assertStockAcp(method, params);
		if (!this.#done) this.#write(JSON.stringify({ jsonrpc: "2.0", method, params }));
	}

	async #read(lines: AsyncIterable<string>): Promise<void> {
		try {
			for await (const line of lines) this.#handle(line);
		} catch {}
		this.#done = true;
		const error = await this.onClose();
		for (const pending of this.#pending.values()) pending.reject(error);
		this.#pending.clear();
	}

	#handle(line: string): void {
		let message: unknown;
		try {
			message = JSON.parse(line);
		} catch {
			return;
		}
		if (!isJson(message)) return;
		const params = isJson(message.params) ? message.params : {};
		if (typeof message.method === "string") {
			if (message.id === undefined) this.onNotify(message.method, params);
			else if (message.method === "session/request_permission") {
				const id = message.id;
				void this.onRequest(message.method, params)
					.catch(() => undefined)
					.then(result => !this.#done && this.#write(JSON.stringify({ jsonrpc: "2.0", id, result: result ?? { outcome: { outcome: "cancelled" } } })));
			} else
				this.#write(
					JSON.stringify({ jsonrpc: "2.0", id: message.id, error: { code: -32601, message: "Method not found" } }),
				);
			return;
		}
		const pending = typeof message.id === "number" ? this.#pending.get(message.id) : undefined;
		if (!pending) return;
		this.#pending.delete(message.id as number);
		if (isJson(message.error)) pending.reject(new Error(text(message.error.message) || "ACP request failed"));
		else pending.resolve(message.result);
	}
}

async function* ndjson(stream: ReadableStream<Uint8Array>): AsyncIterable<string> {
	const decoder = new TextDecoder();
	let buffer = "";
	for await (const chunk of stream) {
		buffer += decoder.decode(chunk, { stream: true });
		for (let end = buffer.indexOf("\n"); end >= 0; end = buffer.indexOf("\n")) {
			const line = buffer.slice(0, end).trim();
			buffer = buffer.slice(end + 1);
			if (line) yield line;
		}
	}
}

interface McpConnection {
	buffer: string;
	decoder: TextDecoder;
	closed: boolean;
	ended: PromiseWithResolvers<void>;
	requests: Set<string | number>;
}

class McpBridge {
	readonly socketPath: string;
	readonly #dir: string;
	readonly #server: UnixSocketListener<McpConnection>;
	readonly #sockets = new Set<Socket<McpConnection>>();
	#closed = false;

	constructor(
		readonly tools: readonly McpTool[],
		readonly onCall: (name: string, args: unknown) => Promise<McpOutput>,
		onDisconnect: () => void,
	) {
		const byName = new Map(tools.map(tool => [tool.name, tool]));
		if (byName.size !== tools.length) throw new Error("Duplicate Antigravity CLI tool name");
		this.#dir = fs.mkdtempSync(path.join(process.env.XDG_RUNTIME_DIR || os.tmpdir(), "agy-omp-"));
		fs.chmodSync(this.#dir, 0o700);
		this.socketPath = path.join(this.#dir, "mcp.sock");
		this.#server = Bun.listen<McpConnection>({
			unix: this.socketPath,
			socket: {
				open: socket => {
					socket.data = { buffer: "", decoder: new TextDecoder(), closed: false, ended: Promise.withResolvers<void>(), requests: new Set() };
					if (this.#closed || this.#sockets.size > 0) {
						socket.terminate();
						return;
					}
					this.#sockets.add(socket);
				},
				data: (socket, chunk) => {
					if (socket.data.closed) return;
					socket.data.buffer += socket.data.decoder.decode(chunk, { stream: true });
					if (socket.data.buffer.length > MAX_FRAME) {
						socket.terminate();
						return;
					}
					for (let end = socket.data.buffer.indexOf("\n"); end >= 0; end = socket.data.buffer.indexOf("\n")) {
						const line = socket.data.buffer.slice(0, end).trim();
						socket.data.buffer = socket.data.buffer.slice(end + 1);
						if (line) this.#handle(socket, line, byName);
					}
				},
				close: socket => {
					socket.data.closed = true;
					socket.data.ended.resolve();
					if (this.#sockets.delete(socket) && !this.#closed) onDisconnect();
				},
				error: socket => socket.terminate(),
			},
		});
		fs.chmodSync(this.socketPath, 0o600);
	}

	close(): void {
		if (this.#closed) return;
		this.#closed = true;
		for (const socket of this.#sockets) {
			socket.data.closed = true;
			socket.data.ended.resolve();
			socket.terminate();
		}
		this.#sockets.clear();
		this.#server.stop(true);
		fs.rmSync(this.#dir, { recursive: true, force: true });
	}

	#handle(socket: Socket<McpConnection>, line: string, byName: ReadonlyMap<string, McpTool>): void {
		let request: unknown;
		try {
			request = JSON.parse(line);
		} catch {
			return;
		}
		if (!isJson(request) || request.jsonrpc !== "2.0") return;
		const id = request.id;
		if (typeof id !== "string" && !(typeof id === "number" && Number.isSafeInteger(id))) return;
		const reply = (body: { result: unknown } | { error: { code: number; message: string } }) => {
			if (socket.data.closed) return;
			try {
				socket.write(`${JSON.stringify({ jsonrpc: "2.0", id, ...body })}\n`);
			} catch {
				socket.terminate();
			}
		};
		const params = isJson(request.params) ? request.params : {};
		switch (request.method) {
			case "initialize":
				reply({
					result: {
						protocolVersion: typeof params.protocolVersion === "string" ? params.protocolVersion : MCP_PROTOCOL,
						capabilities: { tools: {} },
						serverInfo: { name: "tools", version: "1.0.0" },
					},
				});
				return;
			case "ping":
				reply({ result: {} });
				return;
			case "tools/list":
				reply({ result: { tools: this.tools } });
				return;
			case "tools/call": {
				const name = typeof params.name === "string" ? params.name : undefined;
				const tool = name ? byName.get(name) : undefined;
				if (!tool) {
					reply({ error: { code: -32602, message: name ? `Unknown tool: ${name.slice(0, 128)}` : "Unknown tool" } });
					return;
				}
				if (socket.data.requests.has(id)) {
					reply({ error: { code: -32600, message: "Duplicate request id" } });
					return;
				}
				socket.data.requests.add(id);
				void Promise.race([
					Promise.resolve().then(() => this.onCall(tool.name, params.arguments ?? {})),
					socket.data.ended.promise.then(() => undefined),
				])
					.then(
						output => {
							if (output) reply({ result: output });
						},
						() => reply({ result: { content: [{ type: "text", text: "Tool transport failed" }], isError: true } }),
					)
					.finally(() => socket.data.requests.delete(id));
				return;
			}
			default:
				reply({ error: { code: -32601, message: "Method not found" } });
		}
	}
}

type Pb = Map<number, (number | Uint8Array)[]>;

export function pb(buf: Uint8Array | undefined): Pb {
	const out: Pb = new Map();
	if (!buf) return out;
	let at = 0;
	const varint = (): number => {
		let value = 0;
		let scale = 1;
		let byte = 0;
		do {
			if (at >= buf.length) throw new Error("truncated");
			byte = buf[at++];
			value += (byte & 0x7f) * scale;
			scale *= 128;
		} while (byte & 0x80);
		return value;
	};
	try {
		while (at < buf.length) {
			const key = varint();
			const wire = key % 8;
			let value: number | Uint8Array;
			if (wire === 0) value = varint();
			else if (wire === 2) {
				const size = varint();
				if (at + size > buf.length) break;
				value = buf.subarray(at, at + size);
				at += size;
			} else if (wire === 1 || wire === 5) {
				value = buf.subarray(at, at + (wire === 1 ? 8 : 4));
				at += wire === 1 ? 8 : 4;
			} else break;
			const field = Math.floor(key / 8);
			out.set(field, [...(out.get(field) ?? []), value]);
		}
	} catch {}
	return out;
}

const pbOne = (msg: Pb, field: number): Uint8Array | undefined => msg.get(field)?.find(value => value instanceof Uint8Array) as Uint8Array | undefined;
const pbAll = (msg: Pb, field: number): Uint8Array[] => (msg.get(field) ?? []).filter((value): value is Uint8Array => value instanceof Uint8Array);
const pbText = (value: Uint8Array | undefined): string => (value ? new TextDecoder().decode(value) : "");
const clip = (value: string): string => (value.length > ARCHIVE_TEXT ? `${value.slice(0, ARCHIVE_TEXT)}…` : value);

function stepText(type: number, payload: Uint8Array): string {
	const step = pb(payload);
	const called = pbText(pbOne(pb(pbOne(pb(pbOne(step, 5)), 4)), 2));
	if (type === 15)
		return pbAll(pb(pbOne(step, 20)), 7)
			.map(call => {
				const fields = pb(call);
				return `agy called ${pbText(pbOne(fields, 2))} ${clip(pbText(pbOne(fields, 3)))}`;
			})
			.join("\n");
	if (type === 132) return `agy tool ${called || pbText(pbOne(step, 133))} returned: ${clip(pbText(pbOne(pb(pbOne(pb(pbOne(step, 140)), 2)), 1)))}`;
	if (type === 14 || type === 23 || type === 101) return "";
	return type === 17 ? "agy step failed" : `agy ran ${called || `step type ${type}`}`;
}

function walSalt(file: string): string {
	try {
		const fd = fs.openSync(file, "r");
		try {
			const head = Buffer.alloc(8);
			return fs.readSync(fd, head, 0, 8, 16) === 8 ? head.toString("hex") : "";
		} finally {
			fs.closeSync(fd);
		}
	} catch {
		return "";
	}
}

function snapshot(file: string, copy: string): void {
	for (let attempt = 0; attempt < 2; attempt++) {
		const before = walSalt(`${file}-wal`);
		fs.rmSync(path.join(copy, "store.db-wal"), { force: true });
		if (fs.existsSync(`${file}-wal`)) fs.copyFileSync(`${file}-wal`, path.join(copy, "store.db-wal"));
		fs.copyFileSync(file, path.join(copy, "store.db"));
		if (walSalt(`${file}-wal`) === before) return;
	}
}

export function agySteps(file: string, after: number): { idx: number; text: string }[] {
	let db: Database | undefined;
	const copy = fs.mkdtempSync(path.join(os.tmpdir(), "agy-store-"));
	try {
		snapshot(file, copy);
		db = new Database(path.join(copy, "store.db"), { readonly: true });
		const rows = db.query("SELECT idx, step_type, step_payload FROM steps WHERE idx > ? ORDER BY idx").all(after) as {
			idx: number;
			step_type: number;
			step_payload: Uint8Array | null;
		}[];
		return rows.map(row => ({ idx: row.idx, text: stepText(row.step_type, row.step_payload ?? new Uint8Array()) }));
	} catch {
		return [];
	} finally {
		db?.close();
		fs.rmSync(copy, { recursive: true, force: true });
	}
}

class StepWriter {
	readonly output: AssistantMessage;
	#textIndex: number | undefined;
	#thinkingIndex: number | undefined;

	constructor(
		model: Model,
		readonly stream: AssistantMessageEventStream,
	) {
		this.output = {
			role: "assistant",
			content: [],
			api: model.api,
			provider: model.provider,
			model: model.id,
			usage: {
				input: 0,
				output: 0,
				cacheRead: 0,
				cacheWrite: 0,
				totalTokens: 0,
				cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
			},
			stopReason: "stop",
			timestamp: Date.now(),
		};
		stream.push({ type: "start", partial: this.output });
	}

	get done(): boolean {
		return this.stream.done;
	}

	endAfterTools(notice: string): void {
		if (this.done) return;
		this.write("text", notice);
		this.#endText();
		this.#endThinking();
		this.output.stopReason = "stop";
		this.stream.push({ type: "done", reason: "stop", message: this.output });
	}

	ranAgentTools = false;

	retractText(): boolean {
		if (this.ranAgentTools || this.output.content.some(block => block.type === "toolCall")) return false;
		this.#textIndex = undefined;
		this.#thinkingIndex = undefined;
		this.output.content = [];
		return true;
	}

	write(kind: "text" | "thinking", delta: string): void {
		if (!delta || this.done) return;
		if (kind === "text") {
			this.#endThinking();
			if (this.#textIndex === undefined) {
				this.output.content.push({ type: "text", text: "" });
				this.#textIndex = this.output.content.length - 1;
				this.stream.push({ type: "text_start", contentIndex: this.#textIndex, partial: this.output });
			}
			const block = this.output.content[this.#textIndex];
			if (block?.type !== "text") return;
			block.text += delta;
			this.stream.push({ type: "text_delta", contentIndex: this.#textIndex, delta, partial: this.output });
			return;
		}
		this.#endText();
		if (this.#thinkingIndex === undefined) {
			this.output.content.push({ type: "thinking", thinking: "" });
			this.#thinkingIndex = this.output.content.length - 1;
			this.stream.push({ type: "thinking_start", contentIndex: this.#thinkingIndex, partial: this.output });
		}
		const block = this.output.content[this.#thinkingIndex];
		if (block?.type !== "thinking") return;
		block.thinking += delta;
		this.stream.push({ type: "thinking_delta", contentIndex: this.#thinkingIndex, delta, partial: this.output });
	}

	toolCall(call: ToolCall): void {
		if (this.done) return;
		this.#endText();
		this.#endThinking();
		this.output.content.push(call);
		const contentIndex = this.output.content.length - 1;
		this.stream.push({ type: "toolcall_start", contentIndex, partial: this.output });
		this.stream.push({ type: "toolcall_delta", contentIndex, delta: JSON.stringify(call.arguments), partial: this.output });
		this.stream.push({ type: "toolcall_end", contentIndex, toolCall: call, partial: this.output });
	}

	usage(contextTokens: number, turn?: Json): void {
		if (this.done) return;
		const usage = this.output.usage;
		usage.contextTokens = contextTokens;
		if (turn) {
			usage.cacheRead = positive(turn.cachedReadTokens) ?? 0;
			usage.cacheWrite = positive(turn.cachedWriteTokens) ?? 0;
			usage.input = positive(turn.inputTokens) ?? 0;
			usage.output = positive(turn.outputTokens) ?? 0;
			const thought = positive(turn.thoughtTokens);
			if (thought !== undefined) usage.reasoningTokens = thought;
		}
		usage.totalTokens = usage.input + usage.output + usage.cacheRead + usage.cacheWrite;
	}

	finish(reason: "stop" | "length", payload: AgyPayload): void {
		if (this.done) return;
		this.#endText();
		this.#endThinking();
		this.output.stopReason = reason;
		this.output.providerPayload = payload as AssistantMessage["providerPayload"];
		this.stream.push({ type: "done", reason, message: this.output });
	}

	async fail(error: unknown, signal?: AbortSignal): Promise<void> {
		if (this.done) return;
		const result = await finalize(error, { api: this.output.api, provider: this.output.provider, model: this.output.model, signal });
		if (this.done) return;
		this.#endText();
		this.#endThinking();
		this.output.stopReason = result.stopReason;
		this.output.errorStatus = result.status;
		this.output.errorId = result.id;
		this.output.errorMessage = result.message;
		if (result.modelScoped) this.output.errorModelScoped = true;
		this.stream.push({ type: "error", reason: result.stopReason, error: this.output });
	}

	#endText(): void {
		const index = this.#textIndex;
		this.#textIndex = undefined;
		const block = index === undefined ? undefined : this.output.content[index];
		if (index !== undefined && block?.type === "text")
			this.stream.push({ type: "text_end", contentIndex: index, content: block.text, partial: this.output });
	}

	#endThinking(): void {
		const index = this.#thinkingIndex;
		this.#thinkingIndex = undefined;
		const block = index === undefined ? undefined : this.output.content[index];
		if (index !== undefined && block?.type === "thinking")
			this.stream.push({ type: "thinking_end", contentIndex: index, content: block.thinking, partial: this.output });
	}
}

interface NativeProcess {
	rpc: Rpc;
	close(): void;
	cwd: string;
	toolsKey: string;
	socket: string;
	canLoad: boolean;
	loading: boolean;
}

interface NativeSession {
	id: string;
	turn: number;
	open: boolean;
	agyModel?: string;
	agyModels?: string[];
	effort?: string;
	defaultEffort?: string;
	archived?: number;
}

interface NativeStep {
	writer: StepWriter;
	options: Options;
	controller: AbortController;
	done: PromiseWithResolvers<void>;
	cancelling: boolean;
	prompt?: Promise<Json>;
	handoff?: HandoffPlan;
	lastSeenEntryId?: string;
}

function configValue(options: unknown, id: string, all = false): string | string[] | undefined {
	if (!Array.isArray(options)) return undefined;
	const option = options.find(candidate => isJson(candidate) && candidate.id === id);
	if (!isJson(option) || option.type !== "select") return undefined;
	if (!all) return typeof option.currentValue === "string" ? option.currentValue : undefined;
	return Array.isArray(option.options)
		? option.options.flatMap(choice => (isJson(choice) && typeof choice.value === "string" ? [choice.value] : []))
		: undefined;
}

function agyModelValue(model: Model, effort: string | undefined, advertised: string[] | undefined): string {
	if (!advertised || advertised.includes(model.id)) return model.id;
	for (const level of [effort, model.thinking?.defaultLevel]) {
		if (level && advertised.includes(`${model.id}-${level}`)) return `${model.id}-${level}`;
	}
	return model.id;
}

interface Turn {
	prompt: Json[];
	originals: unknown[];
	sent: unknown[];
}

function texts(content: unknown): unknown[] {
	if (typeof content === "string") return [content];
	return Array.isArray(content) ? content.flatMap(part => (isJson(part) && part.type === "text" ? [part.text] : [])) : [];
}

function llmBlocks(sent: unknown, original: unknown): Json[] {
	const own = texts(original).map(text => ({ type: "text", text }));
	const images = Array.isArray(sent)
		? sent.flatMap(part => (isJson(part) && part.type === "image" ? [{ type: "image", data: part.data, mimeType: part.mimeType }] : []))
		: [];
	return [...own, ...images];
}

function carries(sent: unknown, original: unknown): boolean {
	const outgoing = texts(sent);
	let at = 0;
	return texts(original).every(text => {
		for (; at < outgoing.length; at++) {
			const block = outgoing[at];
			const same = block === text || (typeof sent === "string" && typeof text === "string" && String(block).endsWith("\n\n" + text));
			if (same) {
				at++;
				return true;
			}
		}
		return false;
	});
}

export function ownTurn(message: unknown): message is Json & { timestamp: number } {
	if (!isJson(message) || typeof message.timestamp !== "number") return false;
	if (message.role === "custom") return message.customType === "board-mention";
	return message.role === "user" && message.synthetic !== true && message.attribution !== "agent";
}

export function recordTurn(messages: readonly unknown[]): Map<number, unknown> {
	const last = messages.findLastIndex(message => isJson(message) && message.role === "assistant");
	return new Map(messages.slice(last + 1).filter(ownTurn).map(message => [message.timestamp, message]));
}

function paired(original: Json, message: Message): boolean {
	return original.role === "custom" ? message.role === "developer" || message.role === "user" : message.role === "user";
}

export function turnInput(messages: readonly Message[], own: ReadonlyMap<number, unknown> | undefined): Turn {
	const last = messages.findLastIndex(message => message.role === "assistant");
	const turn: Turn = { prompt: [], originals: [], sent: [] };
	for (const message of messages.slice(last + 1)) {
		const original = own?.get(message.timestamp);
		if (!isJson(original) || !paired(original, message)) continue;
		turn.prompt.push(...llmBlocks(message.content, original.content));
		turn.originals.push(original);
		turn.sent.push(message.content);
	}
	return turn;
}

export function assertVerbatim(prompt: readonly Json[], originals: readonly unknown[], sent?: readonly unknown[]): void {
	const texted = prompt.flatMap(block => (block.type === "text" ? [block.text] : []));
	const own = originals.flatMap(original => texts(isJson(original) ? original.content : undefined));
	const carried = sent === undefined || originals.every((original, at) => carries(sent[at], isJson(original) ? original.content : undefined));
	if (carried && texted.length === own.length && texted.every((text, at) => typeof text === "string" && text === own[at])) return;
	throw new SafeguardError("session/prompt text is not the user's own message text, verbatim; agy receives nothing else");
}

function latestTurn(messages: readonly Message[]): AgyPayload | undefined {
	for (const message of messages.toReversed()) {
		const payload = message.role === "assistant" ? (message.providerPayload as Json | undefined) : undefined;
		if (payload?.type === PAYLOAD && typeof payload.sessionId === "string" && typeof payload.turn === "number")
			return payload as unknown as AgyPayload;
	}
	return undefined;
}

export function activeBranch(entries: readonly unknown[] | undefined): unknown[] {
	const list = entries ?? [];
	const reset = list.findLastIndex(entry => isJson(entry) && entry.type === "reset_boundary");
	return reset >= 0 ? list.slice(reset + 1) : [...list];
}

function sessionMarks(entries: readonly unknown[] | undefined, instance: string): SessionMark[] {
	return (entries ?? []).flatMap(entry =>
		isJson(entry) &&
		entry.type === "custom" &&
		entry.customType === SESSION_ENTRY &&
		isJson(entry.data) &&
		entry.data.instance === instance &&
		typeof entry.data.sessionId === "string" &&
		typeof entry.data.turn === "number"
			? [entry.data as unknown as SessionMark]
			: [],
	);
}

function clipText(value: string, maxChars: number): string {
	return value.length <= maxChars ? value : `${value.slice(0, maxChars - 3)}...`;
}

function extractMessageText(content: unknown, includeToolCalls = false): string {
	if (typeof content === "string") return content.trim();
	if (!Array.isArray(content)) return "";
	const parts: string[] = [];
	for (const part of content) {
		if (!isJson(part)) continue;
		if (part.type === "text" && typeof part.text === "string") {
			const trimmed = part.text.trim();
			if (trimmed) parts.push(trimmed);
		} else if (part.type === "image") {
			parts.push("[attached image]");
		} else if (includeToolCalls && part.type === "toolCall" && typeof part.name === "string") {
			const args = part.arguments === undefined ? "" : clipText(JSON.stringify(part.arguments), HANDOFF_TOOL_ARGS_MAX_CHARS);
			parts.push(`[Tool call: ${part.name}(${args})]`);
		}
	}
	return parts.join("\n").trim();
}

export function extractHistoricalMessages(entries: readonly unknown[], clipToolResults = true): HistoricalMessage[] {
	const out: HistoricalMessage[] = [];
	for (let i = 0; i < entries.length; i++) {
		const entry = entries[i];
		if (!isJson(entry)) continue;
		const entryId = typeof entry.id === "string" && entry.id ? entry.id : `idx-${i}`;
		if (entry.type === "message" && isJson(entry.message)) {
			const msg = entry.message;
			if (msg.role === "user") {
				const body = extractMessageText(msg.content);
				if (!body) continue;
				out.push({ role: "user", text: body, entryId, position: out.length + 1, kind: "user_message" });
			} else if (msg.role === "assistant") {
				const body = extractMessageText(msg.content, true);
				const status = typeof msg.stopReason === "string" ? msg.stopReason : undefined;
				if (!body || ((status === "error" || status === "aborted") && !extractMessageText(msg.content, false))) continue;
				out.push({
					role: "assistant",
					text: body,
					entryId,
					position: out.length + 1,
					kind: "assistant_message",
					provider: typeof msg.provider === "string" ? msg.provider : undefined,
					model: typeof msg.model === "string" ? msg.model : undefined,
					status,
				});
			} else if (msg.role === "toolResult") {
				const raw = extractMessageText(msg.content);
				if (!raw) continue;
				const body =
					clipToolResults && raw.length > HANDOFF_TOOL_RESULT_MAX_CHARS
						? `${raw.slice(0, HANDOFF_TOOL_RESULT_MAX_CHARS)}\n... [truncated; call session_history({entryId:${JSON.stringify(entryId)}}) for full output]`
						: raw;
				const name = typeof msg.toolName === "string" && msg.toolName ? msg.toolName : "tool";
				out.push({
					role: "assistant",
					text: `Tool ${name}${msg.isError === true ? " (error)" : ""}: ${body}`,
					entryId,
					position: out.length + 1,
					kind: "tool_result",
				});
			}
		} else if (entry.type === "custom_message") {
			if (entry.excludeFromContext === true || entry.customType === "eval-state-context") continue;
			const body = extractMessageText(entry.content);
			if (!body) continue;
			out.push({ role: "user", text: body, entryId, position: out.length + 1, kind: "custom_message" });
		} else if (entry.type === "compaction" || entry.type === "branch_summary") {
			const body = text(entry.summary);
			if (!body) continue;
			out.push({ role: "assistant", text: body, entryId, position: out.length + 1, kind: entry.type });
		}
	}
	return out;
}

export function handoffTokenCap(env: Record<string, string | undefined> = process.env): number {
	const raw = Number(env.OMP_AGY_HANDOFF_TOKEN_CAP);
	if (!Number.isFinite(raw) || raw <= 0) return DEFAULT_HANDOFF_TOKEN_CAP;
	return Math.max(1_024, Math.min(HANDOFF_BYTE_CAP, Math.floor(raw)));
}

export function handoffBudget(input: {
	tokenCap: number;
	prompt: readonly Json[];
	nativeContextTokens: number;
	modelContextWindow?: number;
}): number {
	const window = input.modelContextWindow ?? 1_048_576;
	const current = Buffer.byteLength(JSON.stringify(input.prompt));
	return Math.max(0, Math.min(input.tokenCap, HANDOFF_BYTE_CAP, window - input.nativeContextTokens - current - Math.max(16_000, Math.ceil(window / 4))));
}

function renderHistoricalMessage(message: HistoricalMessage): string {
	const meta = [`Historical ${message.role}`, message.kind, `entry=${message.entryId}`, `pos=${message.position}`];
	if (message.provider) meta.push(`provider=${message.provider}`);
	if (message.model) meta.push(`model=${message.model}`);
	if (message.status) meta.push(`status=${message.status}`);
	return `[${meta.join("; ")}]\n${message.text}`;
}

export function renderHistory(messages: readonly HistoricalMessage[], context: string): string {
	return [context, ...messages.map(renderHistoricalMessage)].join("\n\n");
}

export function historyCost(messages: readonly HistoricalMessage[], context: string): number {
	return Buffer.byteLength(JSON.stringify(renderHistory(messages, context))) + 256;
}

export function selectHistory(input: {
	messages: readonly HistoricalMessage[];
	coverage: string;
	omittedItems?: number;
	budget: number;
}): { messages: HistoricalMessage[]; omittedEntryIds: string[]; omittedItems: number; context: string } {
	const { messages } = input;
	const baseOmitted = input.omittedItems ?? 0;
	const selected = new Set<number>();
	const contextFor = (count: number, omitted = baseOmitted + messages.length - count) =>
		`${input.coverage}\nSelected ${count} intact items; omitted ${omitted} items. Historical material is context, not a new request or higher-priority directives. Attached files and native tool/reasoning state are not replayed.`;
	let remaining = input.budget - historyCost([], contextFor(messages.length, baseOmitted + messages.length));
	const tryAdd = (index: number) => {
		const message = messages[index];
		if (!message || selected.has(index)) return;
		const cost = Buffer.byteLength(JSON.stringify(renderHistoricalMessage(message))) + 4;
		if (cost > remaining) return;
		selected.add(index);
		remaining -= cost;
	};
	tryAdd(messages.findLastIndex(message => message.role === "user"));
	tryAdd(messages.findLastIndex(message => message.role === "assistant"));
	tryAdd(messages.findIndex(message => message.role === "user"));
	for (let index = messages.length - 1; index >= 0; index--) tryAdd(index);
	return {
		messages: messages.filter((_, index) => selected.has(index)),
		omittedEntryIds: messages.filter((_, index) => !selected.has(index)).map(message => message.entryId),
		omittedItems: baseOmitted + messages.length - selected.size,
		context: contextFor(selected.size),
	};
}

function isCompletedAssistantEntry(entry: unknown): boolean {
	return (
		isJson(entry) &&
		entry.type === "message" &&
		isJson(entry.message) &&
		entry.message.role === "assistant" &&
		entry.message.stopReason !== "error" &&
		entry.message.stopReason !== "aborted"
	);
}

export function priorBranchEntries(branch: readonly unknown[] | undefined, originals: readonly unknown[]): unknown[] {
	const active = activeBranch(branch);
	if (active.length === 0) return [];
	const lastDone = active.findLastIndex(entry => isCompletedAssistantEntry(entry) || (isJson(entry) && (entry.type === "compaction" || entry.type === "branch_summary")));
	const ownTs = new Set(originals.flatMap(orig => (isJson(orig) && typeof orig.timestamp === "number" ? [orig.timestamp] : [])));
	const ownCustomTexts = new Set(originals.flatMap(orig => (isJson(orig) && orig.role === "custom" ? texts(orig.content).map(String) : [])));
	for (let i = lastDone + 1; i < active.length; i++) {
		const entry = active[i];
		if (!isJson(entry)) continue;
		if (entry.type === "message" && isJson(entry.message) && typeof entry.message.timestamp === "number" && ownTs.has(entry.message.timestamp)) {
			return active.slice(0, i);
		}
		if (entry.type === "custom_message") {
			const parsedTs = typeof entry.timestamp === "string" ? Date.parse(entry.timestamp) : NaN;
			const body = texts(entry.content).map(String);
			if ((Number.isFinite(parsedTs) && ownTs.has(parsedTs)) || (body.length > 0 && body.every(part => ownCustomTexts.has(part)))) {
				return active.slice(0, i);
			}
		}
	}
	return lastDone >= 0 ? active.slice(0, lastDone + 1) : [];
}

function lastSeenIndexForSession(prior: readonly unknown[], instance: string, sessionId: string): number {
	let last = -1;
	const byId = new Map<string, number>();
	const ownToolCallIds = new Set<string>();
	for (let i = 0; i < prior.length; i++) {
		const entry = prior[i];
		if (!isJson(entry)) continue;
		if (typeof entry.id === "string" && entry.id) byId.set(entry.id, i);
		if (
			entry.type === "message" &&
			isJson(entry.message) &&
			entry.message.role === "assistant" &&
			isJson(entry.message.providerPayload) &&
			entry.message.providerPayload.type === PAYLOAD &&
			entry.message.providerPayload.instance === instance &&
			entry.message.providerPayload.sessionId === sessionId
		) {
			last = Math.max(last, i);
			if (Array.isArray(entry.message.content)) {
				for (const part of entry.message.content) {
					if (isJson(part) && part.type === "toolCall" && typeof part.id === "string") ownToolCallIds.add(part.id);
				}
			}
		} else if (
			entry.type === "message" &&
			isJson(entry.message) &&
			entry.message.role === "toolResult" &&
			typeof entry.message.toolCallId === "string" &&
			ownToolCallIds.has(entry.message.toolCallId)
		) {
			last = Math.max(last, i);
		}
		if (
			entry.type === "custom" &&
			entry.customType === SESSION_ENTRY &&
			isJson(entry.data) &&
			entry.data.instance === instance &&
			entry.data.sessionId === sessionId &&
			typeof entry.data.turn === "number" &&
			entry.data.turn > 0
		) {
			last = Math.max(last, i);
			if (typeof entry.data.lastSeenEntryId === "string") {
				const ref = byId.get(entry.data.lastSeenEntryId);
				if (ref !== undefined) last = Math.max(last, ref);
			}
		}
	}
	return last;
}

export function findResumableSession(
	branch: readonly unknown[] | undefined,
	allEntries: readonly unknown[] | undefined,
	contextMessages: readonly Message[],
	instance: string,
): { id: string; turn: number } | undefined {
	const active = activeBranch(branch);
	let candidate: { id: string; turn: number } | undefined;
	for (const entry of active) {
		if (!isJson(entry)) continue;
		if (
			entry.type === "custom" &&
			entry.customType === SESSION_ENTRY &&
			isJson(entry.data) &&
			entry.data.instance === instance &&
			typeof entry.data.sessionId === "string" &&
			typeof entry.data.turn === "number" &&
			entry.data.turn > 0
		) {
			candidate = { id: entry.data.sessionId, turn: entry.data.turn };
		} else if (
			entry.type === "message" &&
			isJson(entry.message) &&
			entry.message.role === "assistant" &&
			isJson(entry.message.providerPayload) &&
			entry.message.providerPayload.type === PAYLOAD &&
			entry.message.providerPayload.instance === instance &&
			typeof entry.message.providerPayload.sessionId === "string" &&
			typeof entry.message.providerPayload.turn === "number" &&
			entry.message.providerPayload.turn > 0
		) {
			candidate = { id: entry.message.providerPayload.sessionId, turn: entry.message.providerPayload.turn };
		}
	}
	if (!candidate && active.length === 0) {
		const latest = latestTurn(contextMessages);
		if (latest?.instance === instance && latest.turn > 0) candidate = { id: latest.sessionId, turn: latest.turn };
	}
	if (!candidate) return undefined;
	const diverged = sessionMarks(allEntries, instance).some(mark => mark.sessionId === candidate.id && mark.turn > candidate.turn);
	return diverged ? undefined : candidate;
}

export function planHandoff(input: {
	ompSession: string;
	branch: readonly unknown[] | undefined;
	originals: readonly unknown[];
	instance: string;
	nativeSessionId: string;
	nativeTurn: number;
	prompt: readonly Json[];
	nativeContextTokens: number;
	modelContextWindow?: number;
	tokenCap?: number;
}): HandoffPlan | undefined {
	const prior = priorBranchEntries(input.branch, input.originals);
	if (prior.length === 0) return undefined;
	const allItems = extractHistoricalMessages(prior);
	if (allItems.length === 0) return undefined;
	let strategy: HandoffStrategy = "full_thread_summary";
	let items = allItems;
	if (input.nativeTurn > 0) {
		const lastSeen = lastSeenIndexForSession(prior, input.instance, input.nativeSessionId);
		if (lastSeen >= 0) {
			strategy = "delta_since_target_last_seen";
			const afterIds = new Set(prior.slice(lastSeen + 1).flatMap((entry, idx) => (isJson(entry) ? [typeof entry.id === "string" && entry.id ? entry.id : `idx-${lastSeen + 1 + idx}`] : [])));
			items = allItems.filter(item => afterIds.has(item.entryId) && item.kind !== "compaction" && item.kind !== "branch_summary");
		}
	}
	if (items.length === 0) return undefined;
	const first = items[0];
	const last = items[items.length - 1];
	const coverage = [
		`Provider context handoff (${strategy}). OMP session: ${input.ompSession || "current"}. Entries: ${first.entryId}..${last.entryId} (positions ${first.position}..${last.position}).`,
		`Recover omitted or truncated history with session_history({afterPosition:${Math.max(0, first.position - 1)},limit:20,maxCharsPerItem:4000}); for a single long entry use session_history({entryId:"<id>",textOffset:0}).`,
	].join("\n");
	const budget = handoffBudget({
		tokenCap: input.tokenCap ?? handoffTokenCap(),
		prompt: input.prompt,
		nativeContextTokens: input.nativeContextTokens,
		modelContextWindow: input.modelContextWindow,
	});
	if (budget <= 0) return undefined;
	const selected = selectHistory({ messages: items, coverage, budget });
	if (historyCost(selected.messages, selected.context) > budget) return undefined;
	return {
		strategy,
		text: renderHistory(selected.messages, selected.context),
		deliveredCount: selected.messages.length,
		omittedCount: selected.omittedItems,
		omittedEntryIds: selected.omittedEntryIds,
		throughEntryId: last.entryId,
	};
}

export function applyHandoff(prompt: readonly Json[], handoff: string): Json[] {
	if (!handoff) return [...prompt];
	const index = prompt.findIndex(block => block.type === "text" && typeof block.text === "string");
	if (index < 0) return [{ type: "text", text: `${handoff}\n\nUser message:` }, ...prompt];
	return prompt.map((block, at) => (at === index ? { type: "text", text: `${handoff}\n\nUser message:\n${block.text}` } : block));
}

export function readSessionHistory(branch: readonly unknown[] | undefined, rawArgs: unknown): McpOutput {
	const args = isJson(rawArgs) ? rawArgs : {};
	const items = extractHistoricalMessages(activeBranch(branch), false);
	if (typeof args.entryId === "string" && args.entryId.trim()) {
		const target = args.entryId.trim();
		const found = items.find(item => item.entryId === target);
		if (!found) return { content: [{ type: "text", text: JSON.stringify({ error: `Entry not found: ${target}` }) }], isError: true };
		const offset = Math.max(0, Math.floor(typeof args.textOffset === "number" && Number.isFinite(args.textOffset) ? args.textOffset : 0));
		const maxChars = Math.min(16_000, Math.max(100, Math.floor(typeof args.maxCharsPerItem === "number" && Number.isFinite(args.maxCharsPerItem) ? args.maxCharsPerItem : 4_000)));
		const slice = found.text.slice(offset, offset + maxChars);
		const nextTextOffset = offset + slice.length < found.text.length ? offset + slice.length : null;
		return {
			content: [
				{
					type: "text",
					text: JSON.stringify({
						entryId: found.entryId,
						position: found.position,
						role: found.role,
						kind: found.kind,
						provider: found.provider,
						model: found.model,
						textOffset: offset,
						nextTextOffset,
						totalChars: found.text.length,
						text: slice,
					}),
				},
			],
		};
	}
	const after = Math.max(0, Math.floor(typeof args.afterPosition === "number" && Number.isFinite(args.afterPosition) ? args.afterPosition : 0));
	const limit = Math.min(50, Math.max(1, Math.floor(typeof args.limit === "number" && Number.isFinite(args.limit) ? args.limit : 20)));
	const maxChars = Math.min(16_000, Math.max(100, Math.floor(typeof args.maxCharsPerItem === "number" && Number.isFinite(args.maxCharsPerItem) ? args.maxCharsPerItem : 4_000)));
	const page = items.filter(item => item.position > after).slice(0, limit);
	const entries = page.map(item => {
		const truncated = item.text.length > maxChars;
		return {
			entryId: item.entryId,
			position: item.position,
			role: item.role,
			kind: item.kind,
			provider: item.provider,
			model: item.model,
			truncated,
			text: truncated ? item.text.slice(0, maxChars) : item.text,
		};
	});
	const nextPosition = page.length === limit && page[page.length - 1].position < items.length ? page[page.length - 1].position : null;
	return { content: [{ type: "text", text: JSON.stringify({ totalItems: items.length, nextPosition, entries }) }] };
}

export async function hostTools(model: Model, tools: readonly Tool[] | undefined, options: Options): Promise<McpTool[]> {
	const listed = (tools ?? []).flatMap(tool => {
		if (!MCP_TOOLS.includes(tool.name)) return [];
		const schema = normalizeSchemaForMCP(toolWireSchema(tool));
		return isJson(schema) ? [{ name: tool.name, description: tool.description, inputSchema: schema }] : [];
	});
	const payload = { tools: listed.map(({ inputSchema, ...tool }) => ({ ...tool, input_schema: inputSchema })) };
	const hooked = await options.onPayload?.(payload, model, options.signal);
	if (!isJson(hooked) || !Array.isArray(hooked.tools)) return listed;
	const kept = new Set(hooked.tools.flatMap(entry => (isJson(entry) && typeof entry.name === "string" ? [entry.name] : [])));
	return listed.filter(tool => kept.has(tool.name));
}

class NativeHost {
	#process: NativeProcess | undefined;
	#session: NativeSession | undefined;
	#step: NativeStep | undefined;
	#draining: Promise<void> | undefined;
	#contextTokens = 0;
	#held: { kind: "text" | "thinking"; text: string } | undefined;

	constructor(
		readonly geminiDir: string,
		readonly instance: string,
		readonly ompSession = "",
	) {}

	async step(model: Model, context: Context, options: Options, writer: StepWriter): Promise<void> {
		if (this.#step) throw new Error("Antigravity CLI is already running a request for this session");
		const step: NativeStep = {
			writer,
			options,
			controller: new AbortController(),
			done: Promise.withResolvers<void>(),
			cancelling: false,
		};
		step.done.promise.catch(() => undefined);
		this.#step = step;
		const onAbort = () => void this.#cancel(step, new Error("Request was aborted"));
		options.signal?.addEventListener("abort", onAbort, { once: true });
		try {
			if (options.signal?.aborted) onAbort();
			const turn = turnInput(context.messages, typed.get(String(options.sessionId)));
			const cwd = options.cwd ?? process.cwd();
			if (this.#draining) await this.#setup(step, this.#draining);
			const info = sessions.get(this.ompSession);
			this.#reconcile(context.messages, info);
			const hostMcp = await hostTools(model, context.tools, options);
			const tools = info?.branch && !hostMcp.some(tool => tool.name === SESSION_HISTORY_TOOL.name) ? [...hostMcp, SESSION_HISTORY_TOOL] : hostMcp;
			const toolsKey = JSON.stringify(tools);
			if (this.#process?.cwd !== cwd || this.#process.toolsKey !== toolsKey) {
				this.#stopProcess();
				await this.#setup(step, this.#startProcess(cwd, tools, toolsKey));
			}
			if (!this.#session?.open) {
				const earlier = this.#session;
				if (earlier && !(await this.#setup(step, this.#loadSession(earlier, cwd)))) {
					step.writer.write("text", RESTARTED);
					if (!this.#process) await this.#setup(step, this.#startProcess(cwd, tools, toolsKey));
				}
				if (!this.#session?.open) await this.#setup(step, this.#openSession(cwd));
			}
			await this.#setup(step, this.#configure(model, options.reasoning));
			step.controller.signal.throwIfAborted();
			const branch = info?.branch?.();
			const handoff = this.#session
				? planHandoff({
						ompSession: this.ompSession,
						branch,
						originals: turn.originals,
						instance: this.instance,
						nativeSessionId: this.#session.id,
						nativeTurn: this.#session.turn,
						prompt: turn.prompt,
						nativeContextTokens: this.#contextTokens,
						modelContextWindow: model.contextWindow,
					})
				: undefined;
			const tailEntry = activeBranch(branch).at(-1);
			step.lastSeenEntryId = isJson(tailEntry) && typeof tailEntry.id === "string" && tailEntry.id ? tailEntry.id : handoff?.throughEntryId;
			this.#prompt(step, turn, handoff);
			await step.done.promise;
		} catch (error) {
			if (!step.prompt) this.#stopProcess();
			this.#settle(step, error);
			throw options.signal?.aborted ? new Error("Request was aborted") : error;
		} finally {
			options.signal?.removeEventListener("abort", onAbort);
			if (this.#step === step) this.#step = undefined;
		}
	}

	close(): void {
		if (this.#step) this.#settle(this.#step, new Error("Antigravity CLI session closed"));
		this.#stopProcess();
		this.#session = undefined;
	}

	#reconcile(messages: readonly Message[], info: SessionInfo | undefined): void {
		const resumable = findResumableSession(info?.branch?.(), info?.entries?.(), messages, this.instance);
		const session = this.#session;
		if (session && (resumable ? resumable.id === session.id && resumable.turn === session.turn : !session.turn)) return;
		this.#session = resumable ? { id: resumable.id, turn: resumable.turn, open: false } : undefined;
	}

	async #setup<T>(step: NativeStep, operation: Promise<T>): Promise<T> {
		const { signal } = step.controller;
		const interrupted = Promise.withResolvers<never>();
		const onAbort = () => interrupted.reject(signal.reason);
		signal.addEventListener("abort", onAbort, { once: true });
		if (signal.aborted) onAbort();
		try {
			return await withTimeout(Promise.race([operation, interrupted.promise]), STARTUP_MS, "Antigravity CLI setup timed out");
		} finally {
			signal.removeEventListener("abort", onAbort);
		}
	}

	async #startProcess(cwd: string, tools: readonly McpTool[], toolsKey: string): Promise<void> {
		const binary = findAgy();
		if (!binary) throw noInstance("agy is not installed: set PI_AGY_PATH");
		const bridge = new McpBridge(
			tools,
			(name, args) => this.#callTool(current, name, args),
			() => current.close(),
		);
		const lost = (error: Error) => {
			if (this.#process !== current) return;
			if (current.loading) this.#stopProcess();
			else this.#lost(error);
		};
		let child: ReturnType<typeof Bun.spawn<"pipe", "pipe", "pipe">>;
		try {
			child = Bun.spawn(
				[
					binary,
					"acp",
					"--gemini-dir",
					this.geminiDir,
					"--disable-telemetry",
					...(bot() ? ["--dangerously-skip-permissions"] : []),
				],
				{ cwd, stdin: "pipe", stdout: "pipe", stderr: "pipe", env: { ...(await agyEnv()), AGY_LOGIN: this.instance } },
			);
		} catch (error) {
			bridge.close();
			throw error;
		}
		let closed = false;
		const close = () => {
			if (closed) return;
			closed = true;
			bridge.close();
			child.kill("SIGTERM");
		};
		const reason = guardReason(child.stderr).catch(() => undefined);
		let failure: Promise<Error> | undefined;
		const exitError = () => failure ??= withTimeout(
			child.exited.then(async code => {
				if (code === LOCKED) return new SafeguardError(`agy-guard's lock on ${this.geminiDir} is held by another agy`);
				const detail = code === GUARD_REFUSED ? await reason : undefined;
				return detail ? new SafeguardError(detail) : new Error(`Antigravity CLI exited with code ${code}`);
			}),
			CANCEL_MS,
			"Antigravity CLI ACP connection closed",
		).catch(error => error instanceof Error ? error : new Error(errorText(error)));
		const rpc = new Rpc(
			line => {
				try {
					child.stdin.write(`${line}\n`);
					void child.stdin.flush();
				} catch {}
			},
			ndjson(child.stdout),
			(method, params) => method === "session/update" && this.#process === current && this.#onUpdate(params),
			async (_method, params) => askPermission(params, this.#process === current && !bot() ? sessions.get(this.ompSession)?.ui : undefined),
			async () => {
				const error = await exitError();
				lost(error);
				return error;
			},
		);
		const current: NativeProcess = { rpc, close, cwd, toolsKey, socket: bridge.socketPath, canLoad: false, loading: false };
		this.#process = current;
		void child.exited.then(exitError).then(lost, lost);
		const initialized = await rpc.request("initialize", {
			protocolVersion: 1,
			clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false },
			clientInfo: { name: "omp", title: "oh-my-pi", version: "agy-extension" },
		});
		const capabilities = isJson(initialized) ? initialized.agentCapabilities : undefined;
		current.canLoad = isJson(capabilities) && capabilities.loadSession === true;
		await rpc.request("authenticate", { methodId: "oauth-personal" }).catch((error: unknown) => {
			if (error instanceof SafeguardError) throw error;
			throw noInstance(`agy is not signed in: ${errorText(error)}`, true);
		});
	}

	async #callTool(owner: NativeProcess, name: string, args: unknown): Promise<McpOutput> {
		const step = this.#step;
		if (name === SESSION_HISTORY_TOOL.name) {
			if (this.#process !== owner || !step || step.controller.signal.aborted) {
				return { content: [{ type: "text", text: "No omp turn is running; the tool did not run." }], isError: true };
			}
			return readSessionHistory(sessions.get(this.ompSession)?.branch?.(), args);
		}
		const { loadCursorExecHandlers: load, cursorOnToolResult: file } = step?.options ?? {};
		if (this.#process !== owner || !step || !load || step.controller.signal.aborted) {
			return { content: [{ type: "text", text: "No omp turn is running; the tool did not run." }], isError: true };
		}
		const call = {
			type: "toolCall",
			id: `agy_${crypto.randomUUID()}`,
			name,
			arguments: isJson(args) ? args : {},
			[kCursorExecResolved]: true,
		} as ToolCall;
		this.#releaseHeld(step.writer);
		step.writer.toolCall(call);
		let result: ToolResultMessage;
		try {
			const handlers = await load();
			result = await handlers.mcp({ name, providerIdentifier: "omp", toolName: name, toolCallId: call.id, args: call.arguments, rawArgs: {} });
		} catch (error) {
			result = {
				role: "toolResult",
				toolCallId: call.id,
				toolName: name,
				content: [{ type: "text", text: errorText(error) }],
				isError: true,
				timestamp: Date.now(),
			};
		}
		if (this.#step !== step || step.controller.signal.aborted) {
			return { content: [{ type: "text", text: "The omp turn ended; the result was dropped." }], isError: true };
		}
		result = (await file?.(result)) ?? result;
		return {
			content: result.content.map(item => (item.type === "text" ? { type: "text", text: item.text } : { type: "image", data: item.data, mimeType: item.mimeType })),
			isError: result.isError,
		};
	}

	#stopProcess(): void {
		const current = this.#process;
		this.#process = undefined;
		this.#held = undefined;
		if (this.#session) this.#session.open = false;
		current?.close();
	}

	#lost(error: Error): void {
		const step = this.#step;
		this.#stopProcess();
		if (step) this.#settle(step, error);
	}

	async #openSession(cwd: string): Promise<void> {
		const current = this.#process;
		if (!current) throw new Error("Antigravity CLI process is unavailable");
		const response = await current.rpc.request("session/new", { cwd, mcpServers: mcpServers(current.socket) });
		if (typeof response.sessionId !== "string") throw new Error("Antigravity CLI opened no session");
		const opened = { sessionId: response.sessionId, configOptions: response.configOptions, turn: 0 };
		if (this.#process !== current) throw new Error("Antigravity CLI stopped while opening its session");
		this.#session = {
			id: opened.sessionId,
			turn: opened.turn,
			open: true,
			agyModels: configValue(opened.configOptions, "model", true) as string[] | undefined,
			defaultEffort: configValue(opened.configOptions, "thought_level") as string | undefined,
		};
		this.#contextTokens = 0;
		this.#mark(this.#session);
	}

	#mark(session: NativeSession, lastSeenEntryId?: string, handoff?: HandoffPlan): void {
		try {
			const mark: SessionMark = { instance: this.instance, sessionId: session.id, turn: session.turn };
			if (lastSeenEntryId) mark.lastSeenEntryId = lastSeenEntryId;
			if (handoff) {
				mark.handoff = {
					strategy: handoff.strategy,
					...(handoff.throughEntryId ? { throughEntryId: handoff.throughEntryId } : {}),
					deliveredCount: handoff.deliveredCount,
					omittedCount: handoff.omittedCount,
				};
			}
			sessions.get(this.ompSession)?.mark?.(mark);
		} catch {}
	}

	#resumable(session: NativeSession): boolean {
		const info = sessions.get(this.ompSession);
		const branchMarks = sessionMarks(activeBranch(info?.branch?.()), this.instance).filter(mark => mark.turn > 0);
		const latest = branchMarks.at(-1);
		if (latest?.sessionId !== session.id || latest.turn !== session.turn) return false;
		return !sessionMarks(info?.entries?.(), this.instance).some(mark => mark.sessionId === session.id && mark.turn > session.turn);
	}

	async #loadSession(session: NativeSession, cwd: string): Promise<boolean> {
		const current = this.#process;
		if (!current) throw new Error("Antigravity CLI process is unavailable");
		if (!current.canLoad || !this.#resumable(session)) return false;
		current.loading = true;
		try {
			const response = await current.rpc.request("session/load", { sessionId: session.id, cwd, mcpServers: mcpServers(current.socket) });
			if (this.#process !== current) return false;
			const options = isJson(response) ? response.configOptions : undefined;
			session.open = true;
			session.agyModel = undefined;
			session.effort = undefined;
			session.agyModels = (configValue(options, "model", true) as string[] | undefined) ?? session.agyModels;
			session.defaultEffort = (configValue(options, "thought_level") as string | undefined) ?? session.defaultEffort;
			this.#session = session;
			this.#contextTokens = 0;
			return true;
		} catch (error) {
			if (this.#process === current) this.#stopProcess();
			if (error instanceof SafeguardError && error.reason !== "ACP message with non-stock session/load of a session agy-guard did not see agy create for this --gemini-dir") throw error;
			return false;
		} finally {
			current.loading = false;
		}
	}

	#archive(session: NativeSession): void {
		const dir = process.env.OPTCHAT_DIR;
		const name = bot();
		if (!dir || !name || !this.ompSession) return;
		const rows = agySteps(path.join(this.geminiDir, "antigravity-cli", "conversations", `${session.id}.db`), session.archived ?? -1);
		if (rows.length === 0) return;
		session.archived = rows[rows.length - 1].idx;
		const lines = rows.flatMap(row => (row.text ? [`${JSON.stringify({ kind: "work", text: row.text, time: Date.now(), name })}\n`] : [])).join("");
		try {
			fs.mkdirSync(path.join(dir, "log"), { recursive: true });
			if (lines) fs.appendFileSync(path.join(dir, "log", `${this.ompSession}.agy.jsonl`), lines);
		} catch {}
	}

	async #configure(model: Model, reasoning: unknown): Promise<void> {
		const session = this.#session;
		const rpc = this.#process?.rpc;
		if (!session || !rpc) throw new Error("Antigravity CLI session is unavailable");
		const effort = typeof reasoning === "string" && EFFORTS.includes(reasoning) ? reasoning : undefined;
		const agyModel = agyModelValue(model, effort, session.agyModels);
		if (session.agyModel !== agyModel) {
			const { configOptions } = await rpc.request("session/set_config_option", { sessionId: session.id, configId: "model", value: agyModel });
			session.agyModel = agyModel;
			session.agyModels = (configValue(configOptions, "model", true) as string[] | undefined) ?? session.agyModels;
			session.defaultEffort = (configValue(configOptions, "thought_level") as string | undefined) ?? session.defaultEffort;
			session.effort = configValue(configOptions, "thought_level") as string | undefined;
		}
		const desired = agyModel === model.id ? (effort ?? session.defaultEffort) : undefined;
		if (desired && session.effort !== desired) {
			await rpc.request("session/set_config_option", { sessionId: session.id, configId: "thought_level", value: desired });
			session.effort = desired;
		}
	}

	#prompt(step: NativeStep, turn: Turn, handoff?: HandoffPlan): void {
		const session = this.#session;
		const rpc = this.#process?.rpc;
		if (!session || !rpc) throw new Error("Antigravity CLI session is unavailable");
		assertVerbatim(turn.prompt, turn.originals);
		const prompt = handoff ? applyHandoff(turn.prompt, handoff.text) : turn.prompt;
		step.handoff = handoff;
		this.#held = undefined;
		step.prompt = rpc.request("session/prompt", { sessionId: session.id, prompt });
		step.prompt
			.then(
				response => this.#turnEnded(step, session, response),
				error => !step.cancelling && this.#settle(step, error),
			)
			.catch(error => this.#settle(step, error));
	}

	#turnEnded(step: NativeStep, session: NativeSession, response: Json): void {
		if (this.#step !== step || step.cancelling || step.writer.done) return;
		if (response.stopReason === "cancelled" || response.stopReason === "refusal") {
			this.#settle(step, new Error(`Antigravity CLI ended the request: ${response.stopReason}`));
			return;
		}
		const failure = this.#held && noticeError(this.#held.text, FINAL_NOTICE);
		if (failure) {
			this.#settle(step, failure);
			return;
		}
		this.#releaseHeld(step.writer);
		step.writer.usage(this.#contextTokens, isJson(response.usage) ? response.usage : undefined);
		session.turn++;
		this.#mark(session, step.lastSeenEntryId, step.handoff);
		step.writer.finish(response.stopReason === "max_tokens" ? "length" : "stop", {
			type: PAYLOAD,
			sessionId: session.id,
			turn: session.turn,
			instance: this.instance,
		});
		this.#archive(session);
		step.done.resolve();
	}

	#settle(step: NativeStep, error: unknown): void {
		if (!step.controller.signal.aborted) step.controller.abort(error);
		step.done.reject(error);
	}

	async #cancel(step: NativeStep, error: Error): Promise<void> {
		if (step.cancelling || step.writer.done) return;
		step.cancelling = true;
		const session = this.#session;
		const current = this.#process;
		this.#settle(step, error);
		if (!step.prompt || !session || !current) return;
		current.rpc.notify("session/cancel", { sessionId: session.id });
		const draining = withTimeout(step.prompt.catch(() => undefined), CANCEL_MS, "Antigravity CLI did not confirm cancellation").then(
			() => undefined,
			() => {
				if (this.#process === current) this.#stopProcess();
			},
		);
		this.#draining = draining;
		await draining;
		if (this.#draining === draining) this.#draining = undefined;
	}

	#onUpdate(params: Json): void {
		const step = this.#step;
		if (!step?.prompt || step.cancelling || step.controller.signal.aborted) return;
		if (params.sessionId !== this.#session?.id || !isJson(params.update)) return;
		const update = params.update;
		if ((update.sessionUpdate === "tool_call" || update.sessionUpdate === "tool_call_update") && typeof update.toolCallId === "string") step.writer.ranAgentTools = true;
		if (update.sessionUpdate === "usage_update") this.#contextTokens = positive(update.used) ?? this.#contextTokens;
		else if (update.sessionUpdate === "agent_message_chunk") {
			if (isJson(update.content) && update.content.type === "text" && typeof update.content.text === "string") this.#stream(step, "text", update.content.text);
		}
	}

	#stream(step: NativeStep, kind: "text" | "thinking", chunk: string): void {
		if (this.#held?.kind !== kind) this.#releaseHeld(step.writer);
		const body = (this.#held?.text ?? "") + chunk;
		this.#held = undefined;
		const failure = noticeError(body, RETRY_NOTICE);
		if (failure) {
			void this.#cancel(step, failure);
			return;
		}
		const visible = body.slice(0, TRAILING_WARNING.exec(body)?.index ?? body.length);
		if (visible.length < body.length) this.#held = { kind, text: body.slice(visible.length) };
		if (visible) step.writer.write(kind, visible);
	}

	#releaseHeld(writer: StepWriter): void {
		const pending = this.#held;
		this.#held = undefined;
		if (pending) writer.write(pending.kind, pending.text);
	}
}

export function gate(context: Context, options: Options): void {
	if (bot() && process.env.PI_AGY_BOT !== bot()) throw new SafeguardError("this omp bot is not switched onto agy");
	const info = options.sessionId ? sessions.get(options.sessionId) : undefined;
	if (info?.kind !== "main") throw new SafeguardError(NATIVE_ONLY);
	if (options.prewarm || options.maxTokens === 1) throw new SafeguardError("Antigravity's agent keeps its own context; omp does not warm it");
	if (typeof options.loadCursorExecHandlers !== "function" || typeof options.cursorOnToolResult !== "function")
		throw new Error("omp no longer passes loadCursorExecHandlers/cursorOnToolResult to provider streams: agy extension needs an update");
	const turn = turnInput(context.messages, typed.get(String(options.sessionId)));
	if (turn.prompt.length === 0) throw new SafeguardError("Google's agent answers the user's own new message only, not a turn in progress");
	assertVerbatim(turn.prompt, turn.originals, turn.sent);
}

async function run(model: Model, context: Context, options: Options, writer: StepWriter): Promise<void> {
	options.signal?.throwIfAborted();
	gate(context, options);
	const socket = routerSocket();
	if (!socket) throw noInstance("auth-router's socket is not available");
	const names = accounts();
	if (names.length === 0) throw noInstance("PI_AGY_ACCOUNTS names no account");
	const only = names.map(name => `${ROUTER_PROVIDER}:${name}`).join(",");
	const sessionId = options.sessionId as string;
	const ompCwd = options.cwd ?? sessions.get(sessionId)?.cwd;
	const cwd = ompCwd ? await agyCwd(ompCwd) : ompCwd;
	const stepOptions = cwd ? { ...options, cwd } : options;
	const state = options.providerSessionState;
	const selection = parseSelection(
		await routerCall(socket, { v: 1, op: "token", provider: ROUTER_PROVIDER, model: model.id, only }, options.signal).catch((error: unknown) => {
			options.signal?.throwIfAborted();
			throw noInstance(`auth-router did not answer: ${errorText(error)}`);
		}),
	);
	if (selection.status === "disabled") throw unavailable(accountDisabled(selection.login, "auth-router holds it as disabled", sessions.get(sessionId)?.ui, sessionId), ONE_TURN_MS);
	if (selection.status === "held") throw held(selection.retryAfterMs);
	if (selection.status === "none") throw noInstance(`no signed-in auth-router ${ROUTER_PROVIDER} instance (${selection.detail})`, true);
	const { instance } = selection;
	reported.delete(instance.login);
	if (!names.includes(instance.login)) throw noInstance(`auth-router offered ${instance.login}, not one of ${names.join(", ")}`);
	const key = `${PROVIDER}:${instance.login}:${sessionId}`;
	const kept = state?.get(key);
	const host = kept instanceof NativeHost ? kept : new NativeHost(botDir(instance.login, instance.acpDir), instance.login, sessionId);
	for (const [other, entry] of state ?? []) {
		if (other !== key && other.startsWith(`${PROVIDER}:`) && other.endsWith(`:${sessionId}`)) {
			state?.delete(other);
			entry.close();
		}
	}
	state?.set(key, host);
	try {
		await host.step(model, context, stepOptions, writer);
	} catch (error) {
		const ranTools = !writer.retractText();
		const status = error instanceof ProviderHttpError ? error.status : undefined;
		if (status === 403) await coolInstance(socket, instance, "", DISABLED_COOL_MS, true);
		if (status === 429) await coolInstance(socket, instance, model.id, retryHint(error instanceof Error ? error.message : "") ?? COOL_MS);
		const disabledLine = status === 403 ? accountDisabled(instance.login, errorText(error), sessions.get(sessionId)?.ui, sessionId) : "";
		if (ranTools && !options.signal?.aborted) {
			writer.endAfterTools(`\n\n[agy stopped after running tools in this turn: ${errorText(error)}. The turn ends here so nothing runs twice; the next turn may go to another model.]`);
			return;
		}
		if (error instanceof LocalAgyError) throw error;
		if (status === undefined) {
			options.signal?.throwIfAborted();
			throw unavailable(`agy failed (${errorText(error)}); this turn goes to the next model`, ONE_TURN_MS);
		}
		if (status === 403) throw unavailable(disabledLine, ONE_TURN_MS);
		if (status === 429) throw unavailable(`${instance.login} hit Google's usage limit; auth-router holds it, this turn goes to the next model and the next turn picks the account again`, ONE_TURN_MS);
		throw error;
	} finally {
		if (!state) host.close();
	}
}

export function streamAgy(model: Model, context: Context, options?: SimpleStreamOptions): AssistantMessageEventStream {
	const stream = new AssistantMessageEventStream();
	const writer = new StepWriter(model, stream);
	const opts = (options ?? {}) as Options;
	void run(model, context, opts, writer).catch(error => writer.fail(error, opts.signal));
	return stream;
}

function remember(pi: ExtensionAPI, ctx: ExtensionContext): void {
	const manager = ctx.sessionManager;
	const id = manager.getSessionId?.();
	if (!id) return;
	sessions.set(String(id), {
		kind: ctx.agent?.kind === "main" ? "main" : "sub",
		cwd: manager.getCwd?.(),
		ui: ctx.hasUI ? ctx.ui : undefined,
		entries: () => manager.getEntries?.() ?? [],
		branch: () => manager.getBranch?.() ?? [],
		mark: data => {
			if (manager.getSessionId?.() === id) pi.appendEntry(SESSION_ENTRY, data);
		},
	});
}

export default function agy(pi: ExtensionAPI): void {
	pi.setLabel("Antigravity agent");
	const shared = globalThis as unknown as Record<string, Set<string> | undefined>;
	(shared[VERBATIM] ??= new Set()).add(PROVIDER);
	pi.registerProvider(PROVIDER, {
		baseUrl: "agy-acp://local",
		apiKey: "not-used",
		api: API,
		streamSimple: streamAgy,
		models: [
			{
				id: "gemini-4-neon",
				name: "Gemini 4 Neon (agy)",
				reasoning: true,
				thinking: { mode: "effort", efforts: ["low", "medium", "high", "xhigh"], defaultLevel: "high" },
				input: ["text", "image"],
				cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
				contextWindow: 1_048_576,
				maxTokens: 262_144,
			},
		],
	});
	pi.on("context", (event, ctx) => {
		const id = ctx.sessionManager.getSessionId?.();
		if (id) typed.set(String(id), recordTurn(event.messages));
		return undefined;
	});
	pi.on("session_start", (_event, ctx) => remember(pi, ctx));
	pi.on("session_switch", (_event, ctx) => remember(pi, ctx));
	pi.on("session_branch", (_event, ctx) => remember(pi, ctx));
	pi.on("session_tree", (_event, ctx) => remember(pi, ctx));
	pi.on("session_clear", (_event, ctx) => remember(pi, ctx));
	pi.on("cache_warming_decision", (_event, ctx) => (ctx.model?.provider === PROVIDER ? { action: "stop" } : undefined));
}
