import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

function ternSocket(): string {
	const runDir = process.env.TERN_LUA_RUNTIME_DIR || join(process.env.XDG_RUNTIME_DIR || "/tmp", "tern-lua");
	const rawKey = (process.env.TERN_WINDOW_KEY || "main").trim();
	const key = /^[A-Za-z0-9._-]+$/.test(rawKey) && !rawKey.startsWith(".") && !rawKey.includes("..") ? rawKey.slice(0, 48) : "main";
	return join(runDir, `win-${key}.sock`);
}

const TERN_SOURCE = `_TERN_SOCK = ${JSON.stringify(ternSocket())}\n${readFileSync(join(dirname(new URL(import.meta.url).pathname), "tern.py"), "utf8")}`;
const TERN_USE = /\btern\b|^\s*%(?:load|run)\b/m;
const PROXY_SKIP = new Set(["py", "eval"]);
const DEFAULT_TIMEOUT_MS = 30_000;
const MAX_TIMEOUT_MS = 120_000;
const DESCRIPTION =
	"Persistent CPython kernel: globals persist across calls, the last expression is echoed, top-level await is allowed. " +
	"Prelude helpers: sh(cmd, cwd=None, timeout=None), read(path), write(path, text). " +
	"await tool.<name>(args) calls any live OMP tool (task, message_helper, web_fetch, MCP, ...). " +
	"tern(code, args=None, timeout_ms=30000) / tern.outline() / tern.reset() / tern.cx.<ns>.<method>(*args) drive Tern's live window.luau VM. " +
	"Magics: %load path, %run path, %pip install pkg, %whos, %cd, !cmd. Pass reset to restart the kernel first.";

type ContentPart = { type: "text"; text: string } | { type: "image"; data: string; mimeType: string };
type EvalResult = { content?: ContentPart[]; details?: unknown; isError?: boolean };
type EvalCaller = (name: string, params: Record<string, unknown>, options?: { signal?: AbortSignal }) => Promise<EvalResult>;

export default function pyCodemode(pi: ExtensionAPI): void {
	const pyOnly = process.env.PY_CODEMODE_COLLAPSE !== "0";

	async function runCell(
		ctx: ExtensionContext,
		code: string,
		timeoutSec: number,
		signal?: AbortSignal,
		reset?: boolean,
	): Promise<EvalResult> {
		const callTool = (ctx as unknown as { callTool?: EvalCaller }).callTool;
		if (typeof callTool !== "function") throw new Error("py: ctx.callTool unavailable (extension-call-tool.patch missing)");
		return await callTool("eval", { language: "py", code, timeout: timeoutSec, ...(reset ? { reset: true } : {}) }, { signal });
	}

	const nestedTools = (): string[] => pi.getAllTools().map(tool => tool.name).filter(name => !PROXY_SKIP.has(name)).sort();

	async function syncActiveTools(ctx?: ExtensionContext): Promise<void> {
		if (ctx?.agent?.name === "goldfish" || !pyOnly) return;
		const keep = (process.env.PY_CODEMODE_KEEP || "").split(",").map(name => name.trim()).filter(Boolean);
		const allowed = new Set(["py", "task", "message_helper", ...keep]);
		const active = pi.getActiveTools();
		const next = active.filter(name => allowed.has(name));
		if (!next.includes("py")) next.push("py");
		if (next.length !== active.length || next.some((name, index) => name !== active[index])) await pi.setActiveTools(next);
	}

	pi.registerTool({
		name: "py",
		label: "py",
		description: DESCRIPTION,
		parameters: pi.typebox.Type.Object({
			code: pi.typebox.Type.String({ description: "Python source code to execute." }),
			timeout_ms: pi.typebox.Type.Optional(
				pi.typebox.Type.Number({ description: "Cell deadline in ms (default 30000, max 120000)." }),
			),
			reset: pi.typebox.Type.Optional(pi.typebox.Type.Boolean({ description: "Restart the kernel before running." })),
		}),
		async execute(_toolCallId, params, signal, _onUpdate, ctx) {
			const ms =
				typeof params.timeout_ms === "number"
					? Math.min(MAX_TIMEOUT_MS, Math.max(500, params.timeout_ms))
					: DEFAULT_TIMEOUT_MS;
			let reset = params.reset === true;
			if (TERN_USE.test(params.code)) {
				const install = await runCell(ctx, TERN_SOURCE, 30, signal, reset);
				reset = false;
				if (install.isError) return { content: install.content ?? [], details: install.details, isError: true };
			}
			const result = await runCell(ctx, params.code, Math.max(1, Math.ceil(ms / 1000)), signal, reset);
			return { content: result.content ?? [], details: result.details, isError: result.isError === true };
		},
	});

	pi.registerCommand("py-reset", {
		description: "Reset persistent Python code-mode globals",
		handler: async (_args, ctx) => {
			await runCell(ctx, "pass", 30, undefined, true);
			ctx.ui.notify("Python globals reset.", "info");
		},
	});

	pi.registerTranscriptPresenter(block => {
		if (block.type !== "toolCall" || block.toolName !== "py") return undefined;
		if (block.isError) return "full";
		const code = String((block.args as { code?: unknown } | undefined)?.code ?? "");
		const first = code.split("\n").map(line => line.trim()).find(line => line.length > 0);
		return first ? { compact: { label: [{ t: "py" }, { t: ` ${first.slice(0, 60)}`, s: "code" }] } } : "compact";
	});

	pi.on("session_start", (_event, ctx) => syncActiveTools(ctx));
	pi.on("before_agent_start", async (_event, ctx) => {
		await syncActiveTools(ctx);
		if (!pyOnly || ctx?.agent?.name === "goldfish") return undefined;
		const names = nestedTools();
		if (names.length === 0) return undefined;
		return { additionalContext: `[py nested tools] await tool.<name>(args): ${names.join(", ")}.` } as never;
	});
}
