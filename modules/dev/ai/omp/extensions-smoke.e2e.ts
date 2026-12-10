import { afterEach, beforeEach, describe, expect, it } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { streamSimple, toolWireSchema, validateToolArguments } from "@oh-my-pi/pi-ai";
import * as AIError from "@oh-my-pi/pi-ai/error";
import { ModelRegistry } from "@oh-my-pi/pi-coding-agent/config/model-registry";
import { Settings } from "@oh-my-pi/pi-coding-agent/config/settings";
import { initializeExtensions } from "@oh-my-pi/pi-coding-agent/modes/runtime-init";
import { createAgentSession } from "@oh-my-pi/pi-coding-agent/sdk";
import type { AgentSession } from "@oh-my-pi/pi-coding-agent/session/agent-session";
import type { AuthStorage } from "@oh-my-pi/pi-coding-agent/session/auth-storage";
import { SessionManager } from "@oh-my-pi/pi-coding-agent/session/session-manager";
import { Snowflake } from "@oh-my-pi/pi-utils";
import { createInMemoryAuthStorage } from "./helpers/agent-session-setup";

function configuredExtensions(configYmlPath: string, askInboxPath: string): string[] {
	const parsed = Bun.YAML.parse(fs.readFileSync(configYmlPath, "utf8")) as { extensions?: unknown };
	if (!Array.isArray(parsed?.extensions)) throw new Error("extensions list not found in config.yml");
	const home = process.env.HOME;
	if (!home) throw new Error("HOME unset");
	const exts = parsed.extensions.map(entry => {
		if (typeof entry !== "string") throw new Error("non-string extension entry");
		return entry.replace(/^\/home\/[^/]+\/\.omp\/agent\/ext/, path.join(home, ".omp/agent/ext"));
	});
	exts.push(askInboxPath);
	return exts;
}

describe("finix omp extensions smoke", () => {
	let tempDir: string;
	const authStorages: AuthStorage[] = [];
	const sessions: AgentSession[] = [];
	const savedEnv: Record<string, string | undefined> = {};

	beforeEach(() => {
		tempDir = path.join(os.tmpdir(), `finix-ext-smoke-${Snowflake.next()}`);
		fs.mkdirSync(tempDir, { recursive: true });
		for (const key of ["OPTCHAT_DIR", "OPTCHAT_CACHE_DIR", "OPTCHAT_BOT", "OPTCHAT_BOTS"]) {
			savedEnv[key] = process.env[key];
		}
	});

	afterEach(async () => {
		for (const session of sessions.splice(0)) await session.dispose();
		for (const authStorage of authStorages.splice(0)) authStorage.close();
		for (const [key, val] of Object.entries(savedEnv)) {
			if (val === undefined) delete process.env[key];
			else process.env[key] = val;
		}
		fs.rmSync(tempDir, { recursive: true, force: true });
	});

	it("loads and initializes every configured host extension without error", async () => {
		const cfg = process.env.FINIX_OMP_CONFIG_YML;
		const askInbox = process.env.FINIX_OMP_ASK_INBOX;
		expect(cfg).toBeTruthy();
		expect(askInbox).toBeTruthy();
		const paths = configuredExtensions(cfg!, askInbox!);
		expect(paths.length).toBeGreaterThanOrEqual(13);

		const optchatDir = path.join(tempDir, "optchat-all");
		process.env.OPTCHAT_DIR = optchatDir;
		process.env.OPTCHAT_CACHE_DIR = path.join(tempDir, "optchat-cache-all");

		const authStorage = createInMemoryAuthStorage();
		authStorages.push(authStorage);
		const { session, extensionsResult } = await createAgentSession({
			cwd: tempDir,
			agentDir: tempDir,
			authStorage,
			modelRegistry: new ModelRegistry(authStorage, path.join(tempDir, "models.yml")),
			settings: Settings.isolated(),
			sessionManager: SessionManager.inMemory(),
			disableExtensionDiscovery: true,
			additionalExtensionPaths: paths,
			skills: [],
			contextFiles: [],
			promptTemplates: [],
			slashCommands: [],
			enableMCP: false,
			enableLsp: false,
			skipPythonPreflight: true,
			rules: [],
			preloadedCustomToolPaths: [],
			toolNames: ["read"],
			hasUI: false,
		});
		sessions.push(session);
		expect(extensionsResult.errors).toEqual([]);
		expect(extensionsResult.extensions.length).toBeGreaterThanOrEqual(paths.length);

		const initErrors: string[] = [];
		await initializeExtensions(session, {
			reportSendError: (_action, err) => {
				initErrors.push(err instanceof Error ? err.message : String(err));
			},
			reportRuntimeError: err => {
				initErrors.push(err instanceof Error ? err.message : String(err));
			},
		});
		expect(initErrors).toEqual([]);

		for (const name of ["zoom", "secret", "ask"]) {
			const tool = session.getToolByName(name);
			expect(tool).toBeDefined();
			const wire = toolWireSchema(tool!);
			expect(wire.type).toBe("object");
		}
		console.log(`omp-extensions-smoke: loaded and initialized ${extensionsResult.extensions.length} extensions cleanly`);
	}, 30000);

	it("runs agy as a 0-patch extension: rotation, eval-only MCP, one resolved toolCall paired with its toolResult", async () => {
		const cfg = process.env.FINIX_OMP_CONFIG_YML!;
		const agyExt = configuredExtensions(cfg, process.env.FINIX_OMP_ASK_INBOX!).find(entry => entry.endsWith("/agy.ts"));
		expect(agyExt).toBeTruthy();
		const bin = path.join(tempDir, "bin");
		fs.mkdirSync(bin, { recursive: true });
		const agyBin = path.join(bin, "agy");
		fs.writeFileSync(agyBin, `#!/bin/sh\nexec ${process.execPath} ${process.env.FINIX_OMP_AGY_FAKE} "$@"\n`, { mode: 0o755 });
		fs.writeFileSync(path.join(bin, "nc"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
		const log = path.join(tempDir, "agy.log");
		const cooled = new Set<string>();
		const routerPath = path.join(tempDir, "router.sock");
		const router = Bun.listen<{ buffer: string }>({
			unix: routerPath,
			socket: {
				open: socket => {
					socket.data = { buffer: "" };
				},
				data: (socket, chunk) => {
					socket.data.buffer += new TextDecoder().decode(chunk);
					const end = socket.data.buffer.indexOf("\n");
					if (end < 0) return;
					const request = JSON.parse(socket.data.buffer.slice(0, end));
					let reply: Record<string, unknown> = { ok: true };
					if (request.op === "cool") cooled.add(String(request.id));
					else {
						const login = ["agy1", "agy2"].find(name => !cooled.has(`antigravity-acp:${name}`));
						reply = login ? { ok: true, login, acp_dir: path.join(tempDir, "acp", login) } : { ok: false, retry_after_ms: 1000 };
					}
					socket.write(`${JSON.stringify(reply)}\n`);
				},
			},
		});
		for (const key of ["AUTH_ROUTER_SOCKET", "AGY_BIN", "FAKE_AGY_LOG", "GEMINI_API_KEY", "PATH", "OMP_BOT_NAME"]) savedEnv[key] = process.env[key];
		Object.assign(process.env, { AUTH_ROUTER_SOCKET: routerPath, AGY_BIN: agyBin, FAKE_AGY_LOG: log, GEMINI_API_KEY: "must-not-leak", PATH: `${bin}:${process.env.PATH}` });
		delete process.env.OMP_BOT_NAME;
		try {
			const authStorage = createInMemoryAuthStorage();
			authStorages.push(authStorage);
			const { session, extensionsResult } = await createAgentSession({
				cwd: tempDir,
				agentDir: tempDir,
				authStorage,
				modelRegistry: new ModelRegistry(authStorage, path.join(tempDir, "models.yml")),
				settings: Settings.isolated(),
				sessionManager: SessionManager.inMemory(),
				disableExtensionDiscovery: true,
				additionalExtensionPaths: [agyExt!, process.env.FINIX_OMP_AGY_PROBE!],
				modelPattern: "agy/gemini-4-neon",
				skills: [],
				contextFiles: [],
				promptTemplates: [],
				slashCommands: [],
				enableMCP: false,
				enableLsp: false,
				skipPythonPreflight: true,
				rules: [],
				preloadedCustomToolPaths: [],
				toolNames: ["read", "probe_echo"],
				hasUI: false,
			});
			sessions.push(session);
			expect(extensionsResult.errors).toEqual([]);
			await initializeExtensions(session, { reportSendError: () => {}, reportRuntimeError: () => {} });
			expect(`${session.model?.provider}/${session.model?.id}`).toBe("agy/gemini-4-neon");

			await session.sendUserMessage("hello agy");
			expect(fs.existsSync(log) ? "" : JSON.stringify(session.agent.state.messages.at(-1))).toBe("");

			const probe = (globalThis as unknown as { agyProbe: { runs: number; hooked: { tools?: unknown[] }[] } }).agyProbe;
			const entries = fs.readFileSync(log, "utf8").trim().split("\n").map(line => JSON.parse(line));
			const spawns = entries.filter(entry => entry.ev === "spawn");
			const prompts = entries.filter(entry => entry.ev === "prompt");
			const mcp = entries.filter(entry => entry.ev === "mcp");
			const messages = session.agent.state.messages;
			const assistant = messages.findLast(message => message.role === "assistant");
			const toolResult = messages.find(message => message.role === "toolResult");
			const call = assistant?.role === "assistant" ? assistant.content.find(block => block.type === "toolCall") : undefined;

			expect(cooled.has("antigravity-acp:agy1")).toBe(true);
			expect(spawns.map(entry => entry.login)).toEqual(["agy1", "agy2"]);
			for (const spawn of spawns) {
				expect(spawn.argv).toContain("--disable-telemetry");
				expect(spawn.argv).toContain("--ide-mcp-port");
				expect(spawn.sshTty).toBe("agy-acp-file-auth");
				expect(spawn.gemini).toBeNull();
				expect(spawn.autoUpdate).toBe("1");
			}
			expect(prompts.map(entry => entry.login)).toEqual(["agy1", "agy2"]);
			expect(probe.hooked.some(payload => Array.isArray(payload?.tools))).toBe(true);
			expect(mcp).toEqual([{ login: "agy2", ev: "mcp", tools: ["probe_echo"], result: "echo:ping" }]);
			expect(probe.runs).toBe(1);
			expect(assistant?.role === "assistant" && assistant.stopReason).toBe("stop");
			expect(assistant?.role === "assistant" && assistant.providerPayload).toEqual({ type: "antigravityAgent", sessionId: "fake-agy2", turn: 1, instance: "agy2" });
			expect(call?.type === "toolCall" && call.name).toBe("probe_echo");
			expect(toolResult?.role === "toolResult" && toolResult.toolCallId).toBe(call?.type === "toolCall" ? call.id : "missing");
			expect(messages.filter(message => message.role === "toolResult")).toHaveLength(1);
			expect(JSON.stringify(assistant)).toContain("done: echo:ping");

			const side = streamSimple(session.model!, { messages: [{ role: "user", content: "side", timestamp: Date.now() }] }, { sessionId: "not-a-main-session" });
			const refused = await side.result();
			expect(refused.stopReason).toBe("error");
			expect(refused.errorMessage).toContain("only runs Google's own agent");

			const sessionId = session.sessionManager.getSessionId();
			const progress = streamSimple(
				session.model!,
				{ messages: messages.filter(message => message.role !== "assistant" || message === assistant).slice(0, 3) },
				{ sessionId, loadCursorExecHandlers: async () => ({}), cursorOnToolResult: async () => undefined } as never,
			);
			const midTurn = await progress.result();
			expect(midTurn.errorMessage).toContain("not a turn in progress");
			expect(AIError.is(midTurn.errorId!, AIError.Flag.UsageLimit)).toBe(true);
			const { unavailable } = await import(agyExt!);
			for (const error of [unavailable("probe"), new AIError.ProviderHttpError("Antigravity CLI rate limited: Individual quota reached (RESOURCE_EXHAUSTED).", 429)]) {
				const outcome = await AIError.finalize(error, { api: "agy-native", provider: "agy", model: "gemini-4-neon" });
				expect(AIError.is(outcome.id, AIError.Flag.UsageLimit)).toBe(true);
			}
			console.log("omp-extensions-smoke: agy extension passed rotation, eval-only MCP and single-execution checks");
		} finally {
			router.stop(true);
		}
	}, 60000);
});
