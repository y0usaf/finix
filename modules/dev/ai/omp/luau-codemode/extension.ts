import { type ChildProcess, spawn } from "node:child_process";
import { existsSync, lstatSync, readFileSync } from "node:fs";
import { connect } from "node:net";
import { dirname, join, resolve } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

const WIRE_V = 1;
const WORKER_PATH = join(dirname(new URL(import.meta.url).pathname), "worker.luau");

function detectImageMime(buf: Buffer): string | null {
	if (buf.length >= 8 && buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47) return "image/png";
	if (buf.length >= 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return "image/jpeg";
	if (buf.length >= 6 && (buf.subarray(0, 6).toString("ascii") === "GIF87a" || buf.subarray(0, 6).toString("ascii") === "GIF89a")) return "image/gif";
	if (buf.length >= 12 && buf.subarray(0, 4).toString("ascii") === "RIFF" && buf.subarray(8, 12).toString("ascii") === "WEBP") return "image/webp";
	return null;
}

function loadSeeImage(rawPath: string, cwd: string): { type: "image"; data: string; mimeType: string } {
	const full = resolve(cwd, rawPath);
	const st = lstatSync(full);
	if (!st.isFile() || st.size > 5 * 1024 * 1024) throw new Error(`Invalid image: ${rawPath}`);
	const buf = readFileSync(full);
	const mimeType = detectImageMime(buf);
	if (!mimeType) throw new Error(`Unsupported image format: ${rawPath}`);
	return { type: "image", data: buf.toString("base64"), mimeType };
}

function toJsonSchema(p: unknown): unknown {
	if (p && typeof (p as { toJsonSchema?: () => unknown }).toJsonSchema === "function") {
		try { return (p as { toJsonSchema: () => unknown }).toJsonSchema(); } catch {}
	}
	return p;
}

function ternSocketPath(): string | null {
	const runDir = process.env.TERN_LUA_RUNTIME_DIR || join(process.env.XDG_RUNTIME_DIR || "/tmp", "tern-lua");
	const rawKey = (process.env.TERN_WINDOW_KEY || "main").trim();
	const wkey = /^[A-Za-z0-9._-]+$/.test(rawKey) && !rawKey.startsWith(".") && !rawKey.includes("..") ? rawKey.slice(0, 48) : "main";
	const p = join(runDir, `win-${wkey}.sock`);
	return existsSync(p) ? p : null;
}

function callTernBridge(req: Record<string, unknown>, timeoutMs = 35_000): Promise<{ ok: boolean; text: string; images: string[] }> {
	const sockPath = ternSocketPath();
	if (!sockPath) return Promise.resolve({ ok: false, text: "Tern window bridge socket not found (not running inside Tern with tern-lua plugin).", images: [] });
	return new Promise(resolveP => {
		let settled = false;
		const sock = connect(sockPath);
		const timer = setTimeout(() => {
			if (!settled) {
				settled = true;
				try { sock.destroy(); } catch {}
				resolveP({ ok: false, text: `Tern bridge timeout after ${timeoutMs}ms`, images: [] });
			}
		}, timeoutMs);
		timer.unref();
		let buf = "";
		sock.on("connect", () => {
			sock.write(`${JSON.stringify({ v: WIRE_V, ...req })}\n`);
		});
		sock.on("data", chunk => {
			buf += chunk.toString("utf8");
			const nl = buf.indexOf("\n");
			if (nl !== -1 && !settled) {
				settled = true;
				clearTimeout(timer);
				try { sock.destroy(); } catch {}
				try {
					const res = JSON.parse(buf.slice(0, nl)) as { ok?: boolean; text?: string; images?: string[] };
					resolveP({ ok: res.ok !== false, text: String(res.text || ""), images: Array.isArray(res.images) ? res.images : [] });
				} catch {
					resolveP({ ok: false, text: "Invalid JSON from Tern bridge", images: [] });
				}
			}
		});
		sock.on("error", err => {
			if (!settled) {
				settled = true;
				clearTimeout(timer);
				resolveP({ ok: false, text: `Tern bridge error: ${err.message}`, images: [] });
			}
		});
	});
}

class LuneWorker {
	#child: ChildProcess | null = null;
	#buf = "";
	#seq = 0;
	#readyPromise: Promise<void> | null = null;
	#pendingEval: {
		id: string;
		resolve: (val: Record<string, unknown>) => void;
		reject: (err: Error) => void;
		pause: () => void;
		resume: () => void;
	} | null = null;
	#inFlightHostCalls = 0;
	#onHostCall: (req: Record<string, unknown>) => Promise<{ ok: boolean; text: string; images?: string[] }>;

	constructor(onHostCall: (req: Record<string, unknown>) => Promise<{ ok: boolean; text: string; images?: string[] }>) {
		this.#onHostCall = onHostCall;
	}

	async ensureStarted(cwd: string, toolMeta: unknown[]): Promise<void> {
		if (this.#child && this.#child.exitCode === null && !this.#child.killed && this.#readyPromise) {
			await this.#readyPromise;
			return;
		}
		this.stop();
		const luneBin = process.env.LUAU_LUNE_BIN || "lune";
		const child = spawn(luneBin, ["run", WORKER_PATH], {
			cwd,
			env: { ...process.env },
			stdio: ["pipe", "pipe", "pipe"],
		});
		this.#child = child;
		this.#buf = "";

		let resolveReady!: () => void;
		let rejectReady!: (e: Error) => void;
		this.#readyPromise = new Promise<void>((res, rej) => {
			resolveReady = res;
			rejectReady = rej;
		});

		let initSent = false;
		child.stdout?.on("data", (chunk: Buffer) => {
			this.#buf += chunk.toString("utf8");
			let nl = this.#buf.indexOf("\n");
			while (nl !== -1) {
				const line = this.#buf.slice(0, nl).replace(/\r$/, "");
				this.#buf = this.#buf.slice(nl + 1);
				if (line) {
					try {
						const msg = JSON.parse(line) as Record<string, unknown>;
						if (msg.type === "ready" && !initSent) {
							initSent = true;
							this.#write({ v: WIRE_V, type: "init", tools: toolMeta });
						} else if (msg.type === "init_ok") {
							resolveReady();
						} else if (msg.type === "host_call" && typeof msg.id === "string") {
							const cid = msg.id;
							this.#inFlightHostCalls++;
							this.#pendingEval?.pause();
							void this.#onHostCall(msg)
								.then(res => {
									this.#write({ v: WIRE_V, type: "host_res", id: cid, ok: res.ok, text: res.text, images: res.images || [] });
								})
								.finally(() => {
									this.#inFlightHostCalls = Math.max(0, this.#inFlightHostCalls - 1);
									if (this.#inFlightHostCalls === 0) this.#pendingEval?.resume();
								});
						} else if (msg.type === "eval_res" && this.#pendingEval && msg.id === this.#pendingEval.id) {
							const p = this.#pendingEval;
							this.#pendingEval = null;
							p.resolve(msg);
						}
					} catch {}
				}
				nl = this.#buf.indexOf("\n");
			}
		});

		let stderrTail = "";
		child.stderr?.on("data", (c: Buffer) => { stderrTail = (stderrTail + c.toString("utf8")).slice(-2000); });
		child.once("exit", code => {
			if (this.#child === child) this.#child = null;
			rejectReady(new Error(`lune worker exited (${code}): ${stderrTail}`));
			if (this.#pendingEval) {
				const p = this.#pendingEval;
				this.#pendingEval = null;
				p.reject(new Error(`lune worker exited (${code}): ${stderrTail}`));
			}
		});

		return this.#readyPromise;
	}

	syncTools(toolMeta: unknown[]): void {
		this.#write({ v: WIRE_V, type: "init", tools: toolMeta });
	}

	#write(obj: Record<string, unknown>): void {
		if (this.#child?.stdin?.writable) {
			this.#child.stdin.write(`${JSON.stringify(obj)}\n`);
		}
	}

	async evalCode(code: string, timeoutMs: number, signal?: AbortSignal): Promise<Record<string, unknown>> {
		const id = `e${++this.#seq}`;
		return new Promise((resolveP, rejectP) => {
			let remaining = timeoutMs;
			let startedAt = Date.now();
			let timer: ReturnType<typeof setTimeout> | null = null;
			const clearTimer = () => {
				if (timer !== null) {
					clearTimeout(timer);
					timer = null;
				}
			};
			const arm = () => {
				clearTimer();
				startedAt = Date.now();
				timer = setTimeout(() => {
					if (this.#pendingEval?.id === id) {
						cleanup();
						this.#pendingEval = null;
						this.stop();
						rejectP(new Error(`Luau execution timed out after ${timeoutMs}ms (worker restarted)`));
					}
				}, Math.max(100, remaining));
				timer.unref();
			};
			const pause = () => {
				if (timer !== null) {
					remaining = Math.max(100, remaining - (Date.now() - startedAt));
					clearTimer();
				}
			};
			const resume = () => {
				if (this.#pendingEval?.id === id && timer === null) arm();
			};
			const onAbort = () => {
				if (this.#pendingEval?.id === id) {
					cleanup();
					this.#pendingEval = null;
					this.stop();
					rejectP(new Error("Luau execution aborted"));
				}
			};
			const cleanup = () => {
				clearTimer();
				signal?.removeEventListener("abort", onAbort);
			};
			if (signal?.aborted) {
				rejectP(new Error("Luau execution aborted"));
				return;
			}
			signal?.addEventListener("abort", onAbort, { once: true });
			this.#pendingEval = {
				id,
				resolve: v => { cleanup(); resolveP(v); },
				reject: e => { cleanup(); rejectP(e); },
				pause,
				resume,
			};
			arm();
			this.#write({ v: WIRE_V, type: "eval", id, code });
		});
	}

	reset(): void {
		this.#write({ v: WIRE_V, type: "reset" });
	}

	stop(): void {
		const c = this.#child;
		this.#child = null;
		this.#readyPromise = null;
		this.#inFlightHostCalls = 0;
		if (!c) return;
		try { c.stdin?.end(); } catch {}
		try { c.kill("SIGTERM"); } catch {}
	}
}

export default function luauCodemode(pi: ExtensionAPI): void {
	const sessionId = `omp-${process.pid}-${Math.random().toString(36).slice(2, 8)}`;
	let activeCtx: ExtensionContext | null = null;
	let activeSignal: AbortSignal | undefined;
	let activeImages: Array<{ type: "image"; data: string; mimeType: string }> = [];
	let lastToolSig = "";

	function nestedToolMeta() {
		return pi
			.getAllTools()
			.filter(t => t.name !== "lua" && t.name !== "eval" && t.name !== "python" && t.name !== "report_issue")
			.map(t => ({
				name: t.name,
				description: t.description,
				parameters: toJsonSchema(t.parameters),
			}));
	}

	const worker = new LuneWorker(async req => {
		const kind = String(req.kind || "");
		if (kind === "outline") {
			return callTernBridge({ type: "outline", session_id: sessionId }, 5000);
		}
		if (kind === "tern") {
			const timeoutMs = typeof req.timeout_ms === "number" ? Math.min(120_000, req.timeout_ms) : 30_000;
			return callTernBridge({ type: "lua", session_id: sessionId, code: String(req.code || ""), timeout_ms: timeoutMs }, timeoutMs + 5000);
		}
		if (kind === "tool") {
			const name = String(req.name || "");
			if (!activeCtx?.callTool) {
				return { ok: false, text: `Session callTool bridge unavailable for tool.${name}` };
			}
			try {
				const res = await activeCtx.callTool(name, (req.args || {}) as Record<string, unknown>, { signal: activeSignal });
				const parts: string[] = [];
				for (const block of (res?.content || []) as Array<{ type?: string; text?: string; data?: string; mimeType?: string }>) {
					if (block.type === "text" && typeof block.text === "string") {
						parts.push(block.text);
					} else if (block.type === "image" && typeof block.data === "string" && typeof block.mimeType === "string") {
						if (activeImages.length < 8) activeImages.push({ type: "image", data: block.data, mimeType: block.mimeType });
					}
				}
				const isErr = (res as { isError?: boolean })?.isError === true;
				return { ok: !isErr, text: parts.join("\n") || "(ok)" };
			} catch (err) {
				return { ok: false, text: err instanceof Error ? err.message : String(err) };
			}
		}
		return { ok: false, text: `Unknown host_call kind: ${kind}` };
	});

	const luauOnly = process.env.LUAU_CODEMODE_COLLAPSE !== "0";

	async function syncActiveTools(ctx?: ExtensionContext): Promise<void> {
		if (ctx?.agent?.name === "goldfish") return;
		if (!luauOnly) return;
		const keepExtra = (process.env.LUAU_CODEMODE_KEEP || "").split(",").map(s => s.trim()).filter(Boolean);
		const active = pi.getActiveTools();
		const allowed = new Set(["lua", ...keepExtra]);
		const next = active.filter(n => allowed.has(n));
		if (!next.includes("lua")) next.push("lua");
		if (next.length !== active.length || next.some((x, i) => x !== active[i])) {
			await pi.setActiveTools(next);
		}
	}

	pi.registerTool({
		name: "lua",
		label: "lua",
		description:
			"Persistent Luau code-mode VM and sole top-level tool. Globals, _, _out persist across calls. Has sh(cmd), exec(prog, args), fs.*, json/yaml/toml, http, see(path), tern(code)/tern.outline() for Tern's live window.luau VM (all 17 cx.* namespaces + await), AND tool.<name>(args) for EVERY live OMP tool (built-ins, ask, task, goldfish, message_helper, secret, web_fetch, web_crawl, zoom, MCP tools). Call help() or help('tool.<name>') for exact schemas.",
		parameters: pi.typebox.Type.Object({
			code: pi.typebox.Type.String({ description: "Luau source code to execute." }),
			timeout_ms: pi.typebox.Type.Optional(pi.typebox.Type.Number({ description: "Timeout in ms (default 30000, max 120000)." })),
		}),
		async execute(_toolCallId, params, signal, _onUpdate, ctx) {
			activeCtx = ctx;
			activeSignal = signal;
			activeImages = [];
			const meta = nestedToolMeta();
			const sig = meta.map(m => m.name).sort().join(",");
			await worker.ensureStarted(ctx.cwd, meta);
			if (sig !== lastToolSig) {
				lastToolSig = sig;
				worker.syncTools(meta);
			}
			const timeoutMs = typeof params.timeout_ms === "number" ? Math.min(120_000, Math.max(500, params.timeout_ms)) : 30_000;
			const res = await worker.evalCode(params.code, timeoutMs, signal);
			const textParts: string[] = [];
			if (typeof res.output === "string" && res.output) textParts.push(res.output);
			if (typeof res.value === "string" && res.value) textParts.push(res.value);
			if (res.ok === false && res.error) textParts.push(`error: ${String(res.error)}`);
			const content: Array<{ type: "text"; text: string } | { type: "image"; data: string; mimeType: string }> = [
				{ type: "text", text: textParts.join("\n") || "(ok)" },
			];
			for (const img of activeImages) content.push(img);
			const imgs = Array.isArray(res.images) ? res.images.filter((x): x is string => typeof x === "string") : [];
			for (const p of imgs.slice(0, Math.max(0, 8 - activeImages.length))) {
				try {
					content.push(loadSeeImage(p, ctx.cwd));
				} catch (err) {
					content.push({ type: "text", text: `see() error: ${err instanceof Error ? err.message : String(err)}` });
				}
			}
			return { content, details: { ok: res.ok !== false } };
		},
	});

	pi.registerCommand("luau-reset", {
		description: "Reset persistent Luau code-mode globals",
		handler: async (_args, ctx) => {
			worker.reset();
			await callTernBridge({ type: "reset", session_id: sessionId }, 3000);
			ctx.ui.notify("Luau globals reset.", "info");
		},
	});

	pi.registerTranscriptPresenter(block => {
		if (block.type !== "toolCall" || block.toolName !== "lua") return undefined;
		if (block.isError) return "full";
		const code = String((block.args as { code?: unknown } | undefined)?.code ?? "");
		const first = code.split("\n").map(l => l.trim()).find(l => l.length > 0);
		return first ? { compact: { label: [{ t: "lua" }, { t: ` ${first.slice(0, 60)}`, s: "code" }] } } : "compact";
	});

	pi.on("session_start", (_ev, ctx) => syncActiveTools(ctx));
	pi.on("before_agent_start", async (_ev, ctx) => {
		await syncActiveTools(ctx);
		const parts: string[] = [];
		if (ctx?.agent?.name !== "goldfish" && luauOnly) {
			const names = nestedToolMeta().map(t => t.name).sort();
			if (names.length > 0) {
				parts.push(`[lua nested tools] Call via tool.<name>(args): ${names.join(", ")}. Run help('tool.<name>') for schemas.`);
			}
		}
		if (ternSocketPath()) {
			const out = await callTernBridge({ type: "outline", session_id: sessionId }, 1000);
			if (out.ok && out.text) {
				parts.push(`[Tern window outline]\n${out.text}`);
			}
		}
		if (parts.length > 0) {
			return { additionalContext: parts.join("\n\n") } as never;
		}
		return undefined;
	});
	pi.on("session_clear", () => {
		worker.reset();
		void callTernBridge({ type: "reset", session_id: sessionId }, 2000);
	});
	pi.on("session_switch", () => {
		worker.reset();
		void callTernBridge({ type: "reset", session_id: sessionId }, 2000);
	});
	pi.on("session_shutdown", () => {
		worker.stop();
	});
}
