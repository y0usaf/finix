import { type ChildProcess, spawn } from "node:child_process";
import { existsSync, lstatSync, readFileSync } from "node:fs";
import { connect } from "node:net";
import { dirname, join, resolve } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

const WIRE_V = 1;
const WORKER_PATH = join(dirname(new URL(import.meta.url).pathname), "worker.py");

type ImagePart = { type: "image"; data: string; mimeType: string };
type ContentPart = { type: "text"; text: string } | ImagePart;

function detectImageMime(buf: Buffer): string | null {
	if (buf.length >= 8 && buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47) return "image/png";
	if (buf.length >= 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return "image/jpeg";
	if (buf.length >= 6 && (buf.subarray(0, 6).toString("ascii") === "GIF87a" || buf.subarray(0, 6).toString("ascii") === "GIF89a")) return "image/gif";
	if (buf.length >= 12 && buf.subarray(0, 4).toString("ascii") === "RIFF" && buf.subarray(8, 12).toString("ascii") === "WEBP") return "image/webp";
	return null;
}

function loadSeeImage(rawPath: string, cwd: string): ImagePart {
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
		try {
			return (p as { toJsonSchema: () => unknown }).toJsonSchema();
		} catch {}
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

type EvalScope = {
	ctx: ExtensionContext;
	signal?: AbortSignal;
	images: ImagePart[];
};

class PyWorker {
	#child: ChildProcess | null = null;
	#buf = "";
	#seq = 0;
	#readyPromise: Promise<void> | null = null;
	#evalQueue: Promise<void> = Promise.resolve();
	#pendingEval: {
		id: string;
		scope: EvalScope;
		resolve: (val: Record<string, unknown>) => void;
		reject: (err: Error) => void;
		pause: () => void;
		resume: () => void;
	} | null = null;
	#inFlightHostCalls = 0;
	#onHostCall: (req: Record<string, unknown>, scope: EvalScope) => Promise<{ ok: boolean; text: string }>;

	constructor(onHostCall: (req: Record<string, unknown>, scope: EvalScope) => Promise<{ ok: boolean; text: string }>) {
		this.#onHostCall = onHostCall;
	}

	async ensureStarted(cwd: string, toolMeta: unknown[]): Promise<void> {
		if (this.#child && this.#child.exitCode === null && !this.#child.killed && this.#readyPromise) {
			await this.#readyPromise;
			return;
		}
		this.stop();
		const pyBin = process.env.PY_CODEMODE_BIN || "python3";
		const child = spawn(pyBin, ["-u", WORKER_PATH], {
			cwd,
			env: { ...process.env },
			stdio: ["pipe", "pipe", "pipe"],
			detached: true,
		});
		this.#child = child;
		this.#buf = "";

		let resolveReady!: () => void;
		let rejectReady!: (e: Error) => void;
		let readySettled = false;
		this.#readyPromise = new Promise<void>((res, rej) => {
			resolveReady = () => {
				if (!readySettled) {
					readySettled = true;
					res();
				}
			};
			rejectReady = err => {
				if (!readySettled) {
					readySettled = true;
					rej(err);
				}
			};
		});

		let stderrTail = "";
		child.stderr?.on("data", chunk => {
			stderrTail = (stderrTail + chunk.toString("utf8")).slice(-2000);
		});

		const failChild = (err: Error) => {
			if (this.#child === child) this.#child = null;
			this.#readyPromise = null;
			rejectReady(err);
			const p = this.#pendingEval;
			if (p) {
				this.#pendingEval = null;
				p.reject(err);
			}
		};

		child.once("error", err => {
			failChild(new Error(`python3 worker spawn error (${pyBin}): ${err.message}`));
		});

		child.stdout?.on("data", chunk => {
			this.#buf += chunk.toString("utf8");
			for (;;) {
				const nl = this.#buf.indexOf("\n");
				if (nl === -1) break;
				const line = this.#buf.slice(0, nl).trim();
				this.#buf = this.#buf.slice(nl + 1);
				if (!line) continue;
				let msg: Record<string, unknown>;
				try {
					msg = JSON.parse(line) as Record<string, unknown>;
				} catch {
					continue;
				}
				if (msg.type === "ready") {
					this.#send({ v: WIRE_V, type: "init", tools: toolMeta });
					resolveReady();
				} else if (msg.type === "eval_res") {
					const p = this.#pendingEval;
					if (p && msg.id === p.id) {
						this.#pendingEval = null;
						p.resolve(msg);
					}
				} else if (msg.type === "host_call") {
					const id = String(msg.id ?? "");
					const cur = this.#pendingEval;
					if (!cur) {
						this.#send({ v: WIRE_V, type: "host_res", id, ok: false, text: "No active eval scope" });
						continue;
					}
					this.#inFlightHostCalls++;
					if (this.#inFlightHostCalls === 1) cur.pause();
					void this.#onHostCall(msg, cur.scope)
						.then(r => {
							this.#send({ v: WIRE_V, type: "host_res", id, ok: r.ok, text: r.text });
						})
						.catch(err => {
							this.#send({ v: WIRE_V, type: "host_res", id, ok: false, text: err instanceof Error ? err.message : String(err) });
						})
						.finally(() => {
							this.#inFlightHostCalls = Math.max(0, this.#inFlightHostCalls - 1);
							if (this.#inFlightHostCalls === 0) this.#pendingEval?.resume();
						});
				}
			}
		});

		child.on("exit", code => {
			failChild(new Error(`python3 worker exited (${code}): ${stderrTail}`));
		});

		await this.#readyPromise;
	}

	#send(obj: Record<string, unknown>): void {
		if (!this.#child || !this.#child.stdin || this.#child.stdin.destroyed) return;
		try {
			this.#child.stdin.write(`${JSON.stringify(obj)}\n`);
		} catch {}
	}

	syncTools(toolMeta: unknown[]): void {
		this.#send({ v: WIRE_V, type: "sync_tools", tools: toolMeta });
	}

	reset(): void {
		this.#send({ v: WIRE_V, type: "reset" });
	}

	enqueueEval(
		code: string,
		timeoutMs: number,
		scope: EvalScope,
		prepare: () => Promise<void>,
	): Promise<Record<string, unknown>> {
		const run = this.#evalQueue.then(async () => {
			await prepare();
			return await this.#evalCode(code, timeoutMs, scope);
		});
		this.#evalQueue = run.then(
			() => undefined,
			() => undefined,
		);
		return run;
	}

	#evalCode(code: string, timeoutMs: number, scope: EvalScope): Promise<Record<string, unknown>> {
		const id = `e${++this.#seq}`;
		return new Promise((resolveP, rejectP) => {
			let remaining = timeoutMs;
			let startedAt = Date.now();
			let timer: ReturnType<typeof setTimeout> | null = null;
			let settled = false;

			const cleanup = () => {
				if (timer) {
					clearTimeout(timer);
					timer = null;
				}
				if (scope.signal) scope.signal.removeEventListener("abort", onAbort);
			};

			const arm = () => {
				if (settled || timer) return;
				startedAt = Date.now();
				timer = setTimeout(() => {
					if (settled) return;
					settled = true;
					cleanup();
					if (this.#pendingEval?.id === id) this.#pendingEval = null;
					this.stop();
					resolveP({ ok: false, output: "", error: `py timed out after ${timeoutMs}ms (worker restarted)` });
				}, Math.max(50, remaining));
				timer.unref();
			};

			const pause = () => {
				if (timer) {
					clearTimeout(timer);
					timer = null;
					remaining = Math.max(50, remaining - (Date.now() - startedAt));
				}
			};

			const resume = () => {
				if (!settled && !timer) arm();
			};

			const onAbort = () => {
				if (settled) return;
				settled = true;
				cleanup();
				if (this.#pendingEval?.id === id) this.#pendingEval = null;
				this.stop();
				resolveP({ ok: false, output: "", error: "aborted" });
			};

			if (scope.signal) {
				if (scope.signal.aborted) {
					onAbort();
					return;
				}
				scope.signal.addEventListener("abort", onAbort, { once: true });
			}

			this.#pendingEval = {
				id,
				scope,
				resolve: val => {
					if (settled) return;
					settled = true;
					cleanup();
					resolveP(val);
				},
				reject: err => {
					if (settled) return;
					settled = true;
					cleanup();
					rejectP(err);
				},
				pause,
				resume,
			};

			arm();
			this.#send({ v: WIRE_V, type: "eval", id, code });
		});
	}

	stop(): void {
		const child = this.#child;
		this.#child = null;
		this.#readyPromise = null;
		this.#inFlightHostCalls = 0;
		if (child && child.pid) {
			try {
				process.kill(-child.pid, "SIGTERM");
			} catch {
				try { child.kill("SIGTERM"); } catch {}
			}
			const pid = child.pid;
			const killer = setTimeout(() => {
				try { process.kill(-pid, "SIGKILL"); } catch {}
			}, 400);
			killer.unref();
		}
	}
}

export default function pyCodemode(pi: ExtensionAPI): void {
	const sessionId = `omp-${process.pid}`;
	let lastToolSig = "";

	function nestedToolMeta(): Array<{ name: string; description: string; parameters: unknown }> {
		const all = pi.getAllTools();
		return all
			.filter(t => t.name !== "py")
			.map(t => ({
				name: t.name,
				description: t.description || "",
				parameters: toJsonSchema(t.parameters),
			}));
	}

	const worker = new PyWorker(async (req, scope) => {
		const kind = String(req.kind ?? "");
		if (kind === "tern") {
			const treq = (req.req && typeof req.req === "object" ? req.req : {}) as Record<string, unknown>;
			const res = await callTernBridge({ ...treq, session_id: sessionId }, typeof treq.timeout_ms === "number" ? treq.timeout_ms + 5000 : 35_000);
			for (const p of res.images) {
				try {
					scope.images.push(loadSeeImage(p, scope.ctx.cwd));
				} catch {}
			}
			return { ok: res.ok, text: res.text };
		}
		if (kind === "tool") {
			const name = String(req.name ?? "");
			const args = (req.args && typeof req.args === "object" ? req.args : {}) as Record<string, unknown>;
			const callTool = (scope.ctx as unknown as {
				callTool?: (
					n: string,
					a: Record<string, unknown>,
					sig?: AbortSignal,
				) => Promise<{ content: Array<{ type: string; text?: string; data?: string; mimeType?: string }>; isError?: boolean }>;
			}).callTool;
			if (typeof callTool !== "function") {
				return { ok: false, text: "ctx.callTool unavailable (OMP patch missing)" };
			}
			try {
				const res = await callTool(name, args, scope.signal);
				const texts: string[] = [];
				for (const block of res.content || []) {
					if (block.type === "text" && typeof block.text === "string") {
						texts.push(block.text);
					} else if (block.type === "image" && typeof block.data === "string" && typeof block.mimeType === "string") {
						scope.images.push({ type: "image", data: block.data, mimeType: block.mimeType });
					}
				}
				return { ok: !res.isError, text: texts.join("\n") };
			} catch (err) {
				return { ok: false, text: err instanceof Error ? err.message : String(err) };
			}
		}
		return { ok: false, text: `Unknown host_call kind: ${kind}` };
	});

	const pyOnly = process.env.PY_CODEMODE_COLLAPSE !== "0";

	async function syncActiveTools(ctx?: ExtensionContext): Promise<void> {
		if (ctx?.agent?.name === "goldfish") return;
		if (!pyOnly) return;
		const defaultKeep = ["task", "message_helper"];
		const keepExtra = (process.env.PY_CODEMODE_KEEP || "").split(",").map(s => s.trim()).filter(Boolean);
		const active = pi.getActiveTools();
		const allowed = new Set(["py", ...defaultKeep, ...keepExtra]);
		const next = active.filter(n => allowed.has(n));
		if (!next.includes("py")) next.push("py");
		if (next.length !== active.length || next.some((x, i) => x !== active[i])) {
			await pi.setActiveTools(next);
		}
	}

	pi.registerTool({
		name: "py",
		label: "py",
		description:
			"Persistent CPython code-mode VM alongside top-level task/message_helper. Globals, _, _out, _full persist across calls; last expression auto-returns. Helpers: sh(cmd, cwd, timeout, check), edit(path, old, new), see(path_or_bytes), tern(code, args)/tern.outline()/tern.cx.<ns>.<method>(*args) for Tern's live window.luau VM, AND tool.<name>(args) for EVERY live OMP tool (ask, task, goldfish, message_helper, secret, web_fetch, web_crawl, MCP tools). Call help() or help('tool.<name>') for exact schemas.",
		parameters: pi.typebox.Type.Object({
			code: pi.typebox.Type.String({ description: "Python source code to execute." }),
			timeout_ms: pi.typebox.Type.Optional(pi.typebox.Type.Number({ description: "Timeout in ms (default 30000, max 120000)." })),
		}),
		async execute(_toolCallId, params, signal, _onUpdate, ctx) {
			const scope: EvalScope = { ctx, signal, images: [] };
			const timeoutMs = typeof params.timeout_ms === "number" ? Math.min(120_000, Math.max(500, params.timeout_ms)) : 30_000;
			const res = await worker.enqueueEval(params.code, timeoutMs, scope, async () => {
				const meta = nestedToolMeta();
				const sig = meta.map(m => m.name).sort().join(",");
				await worker.ensureStarted(ctx.cwd, meta);
				if (sig !== lastToolSig) {
					lastToolSig = sig;
					worker.syncTools(meta);
				}
			});
			const textParts: string[] = [];
			if (typeof res.output === "string" && res.output) textParts.push(res.output);
			if (res.ok === false && res.error) textParts.push(String(res.error));
			const content: ContentPart[] = [{ type: "text", text: textParts.join("\n") || "(ok)" }];
			for (const img of scope.images) content.push(img);
			const imgs = Array.isArray(res.images) ? res.images : [];
			for (const item of imgs.slice(0, Math.max(0, 8 - scope.images.length))) {
				if (item && typeof item === "object") {
					const rec = item as { path?: unknown; data?: unknown; mimeType?: unknown };
					if (typeof rec.data === "string" && typeof rec.mimeType === "string") {
						content.push({ type: "image", data: rec.data, mimeType: rec.mimeType });
					} else if (typeof rec.path === "string") {
						try {
							content.push(loadSeeImage(rec.path, ctx.cwd));
						} catch (err) {
							content.push({ type: "text", text: `see() error: ${err instanceof Error ? err.message : String(err)}` });
						}
					}
				}
			}
			return { content, details: { ok: res.ok !== false }, isError: res.ok === false };
		},
	});

	pi.registerCommand("py-reset", {
		description: "Reset persistent Python code-mode globals",
		handler: async (_args, ctx) => {
			worker.reset();
			await callTernBridge({ type: "reset", session_id: sessionId }, 3000);
			ctx.ui.notify("Python globals reset.", "info");
		},
	});

	pi.registerTranscriptPresenter(block => {
		if (block.type !== "toolCall" || block.toolName !== "py") return undefined;
		if (block.isError) return "full";
		const code = String((block.args as { code?: unknown } | undefined)?.code ?? "");
		const first = code.split("\n").map(l => l.trim()).find(l => l.length > 0);
		return first ? { compact: { label: [{ t: "py" }, { t: ` ${first.slice(0, 60)}`, s: "code" }] } } : "compact";
	});

	pi.on("session_start", (_ev, ctx) => syncActiveTools(ctx));
	pi.on("before_agent_start", async (_ev, ctx) => {
		await syncActiveTools(ctx);
		const parts: string[] = [];
		if (ctx?.agent?.name !== "goldfish" && pyOnly) {
			const names = nestedToolMeta().map(t => t.name).sort();
			if (names.length > 0) {
				parts.push(`[py nested tools] Call via tool.<name>(args): ${names.join(", ")}. Run help('tool.<name>') for schemas.`);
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
