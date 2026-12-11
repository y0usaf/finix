import { afterEach, beforeEach, describe, expect, it } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { streamSimple } from "@oh-my-pi/pi-ai";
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

const KEYS = ["PATH", "AUTH_ROUTER_SOCKET", "AGY_BIN", "AGY_ACCOUNT", "GEMINI_API_KEY", "OMP_BOT_NAME"];

describe("finix agy extension behind agy-guard", () => {
	let tempDir: string;
	const authStorages: AuthStorage[] = [];
	const sessions: AgentSession[] = [];
	const savedEnv: Record<string, string | undefined> = {};

	beforeEach(() => {
		tempDir = path.join(os.tmpdir(), `finix-agy-smoke-${Snowflake.next()}`);
		fs.mkdirSync(path.join(tempDir, "acp"), { recursive: true });
		for (const key of KEYS) savedEnv[key] = process.env[key];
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

	it("sends only the user's own words, uses only AGY_ACCOUNT, and falls back to another model instead of another account", async () => {
		const log = path.join(process.env.HOME!, "fake-agy.log");
		fs.rmSync(log, { force: true });
		const cooled = new Map<string, string>();
		const asked: Record<string, unknown>[] = [];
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
					socket.data.buffer = "";
					let reply: Record<string, unknown> = { ok: true };
					if (request.op === "cool") cooled.set(String(request.id), String(request.duration));
					else {
						asked.push(request);
						const ready = ["agy1", "agy2"].filter(name => !cooled.has(`antigravity-acp:${name}`) && (!request.only || request.only === `antigravity-acp:${name}`));
						const login = ready[0];
						reply = login ? { ok: true, login, acp_dir: path.join(tempDir, "acp", login) } : { ok: true, http_status: 429, retry_ms: 3_600_000, login_id: "" };
					}
					socket.write(`${JSON.stringify(reply)}\n`);
				},
			},
		});
		const bin = path.join(tempDir, "bin");
		fs.mkdirSync(bin);
		fs.writeFileSync(path.join(bin, "nc"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
		Object.assign(process.env, {
			PATH: `${bin}:${process.env.PATH}`,
			AUTH_ROUTER_SOCKET: routerPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			AGY_ACCOUNT: "agy2",
			GEMINI_API_KEY: "must-not-leak",
		});
		delete process.env.OMP_BOT_NAME;
		try {
			const authStorage = createInMemoryAuthStorage();
			authStorages.push(authStorage);
			const { session, extensionsResult } = await createAgentSession({
				cwd: tempDir,
				agentDir: tempDir,
				authStorage,
				modelRegistry: new ModelRegistry(authStorage, path.join(tempDir, "models.yml")),
				settings: Settings.isolated({
					modelRoles: { default: "agy/gemini-4-neon" },
					retry: { fallbackChains: { default: ["probe/opus"] }, fallbackOn: "usage-limit" },
				}),
				sessionManager: SessionManager.inMemory(tempDir),
				disableExtensionDiscovery: true,
				additionalExtensionPaths: [process.env.FINIX_OMP_AGY_EXT!, process.env.FINIX_OMP_MSG_TIMESTAMPS!, process.env.FINIX_OMP_AGY_PROBE!],
				modelPattern: "agy/gemini-4-neon",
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
			expect(fs.existsSync(log) ? "" : JSON.stringify(session.agent.state.messages.slice(-2))).toBe("");
			const entries = () => fs.readFileSync(log, "utf8").trim().split("\n").map(line => JSON.parse(line));
			const sent = (login: string, method: string) =>
				entries().filter(entry => entry.ev === "line" && entry.login === login && JSON.parse(entry.line).method === method);
			const spawns = entries().filter(entry => entry.ev === "spawn");
			const probe = (globalThis as unknown as { agyProbe: { runs: number; hooked: { tools?: unknown[] }[]; fallback: string[] } }).agyProbe;
			const messages = session.agent.state.messages;
			const assistant = messages.findLast(message => message.role === "assistant");
			const toolResult = messages.find(message => message.role === "toolResult");
			const call = assistant?.role === "assistant" ? assistant.content.find(block => block.type === "toolCall") : undefined;

			console.log(`agy smoke: session/new as sent through agy-guard: ${sent("agy2", "session/new")[0]?.line}`);
			console.log(`agy smoke: first session/prompt as sent through agy-guard: ${sent("agy2", "session/prompt")[0]?.line}`);
			expect(spawns.map(entry => entry.login)).toEqual(["agy2"]);
			for (const spawn of spawns) {
				expect(spawn.argv.slice(0, 1)).toEqual(["acp"]);
				expect(spawn.argv).toContain("--disable-telemetry");
				expect(spawn.argv).toContain("--ide-mcp-port");
				expect(spawn.env).not.toContain("GEMINI_API_KEY");
				expect(spawn.env).not.toContain("AGY_ACCOUNT");
			}
			expect(asked.map(request => request.only)).toEqual(["antigravity-acp:agy2"]);
			expect(sent("agy2", "session/new").map(entry => JSON.parse(entry.line).params)).toEqual([{ cwd: tempDir, mcpServers: [] }]);
			expect(sent("agy2", "session/prompt").map(entry => JSON.parse(entry.line).params)).toEqual([
				{ sessionId: "fake-agy2", prompt: [{ type: "text", text: "hello agy" }] },
			]);
			expect(probe.hooked.some(payload => Array.isArray(payload?.tools))).toBe(true);
			expect(entries().filter(entry => entry.ev === "mcp")).toEqual([{ login: "agy2", ev: "mcp", tools: ["probe_echo"], result: "echo:ping" }]);
			expect(probe.runs).toBe(1);
			expect(assistant?.role === "assistant" && assistant.providerPayload).toEqual({ type: "antigravityAgent", sessionId: "fake-agy2", turn: 1, instance: "agy2" });
			expect(call?.type === "toolCall" && call.name).toBe("probe_echo");
			expect(toolResult?.role === "toolResult" && toolResult.toolCallId).toBe(call?.type === "toolCall" ? call.id : "missing");
			expect(JSON.stringify(assistant)).toContain("done: echo:ping");

			const side = streamSimple(session.model!, { messages: [{ role: "user", content: "side", timestamp: Date.now() }] }, { sessionId: "not-a-main-session" });
			expect((await side.result()).errorMessage).toContain("only runs Google's own agent");

			const sessionId = session.sessionManager.getSessionId();
			const progress = streamSimple(
				session.model!,
				{ messages: messages.filter(message => message.role !== "assistant" || message === assistant).slice(0, 3) },
				{ sessionId, loadCursorExecHandlers: async () => ({}), cursorOnToolResult: async () => undefined } as never,
			);
			const midTurn = await progress.result();
			expect(midTurn.errorMessage).toContain("not a turn in progress");
			expect(AIError.is(midTurn.errorId!, AIError.Flag.UsageLimit)).toBe(true);

			await session.sendUserMessage("second turn");
			const last = session.agent.state.messages.findLast(message => message.role === "assistant");
			expect(sent("agy2", "session/prompt").map(entry => JSON.parse(entry.line).params.prompt)).toEqual([
				[{ type: "text", text: "hello agy" }],
				[{ type: "text", text: "second turn" }],
			]);
			expect(cooled.has("antigravity-acp:agy2")).toBe(true);
			expect(entries().some(entry => entry.login === "agy1")).toBe(false);
			expect(asked.every(request => request.only === "antigravity-acp:agy2")).toBe(true);
			expect(probe.fallback).toContain("probe/opus");
			expect(last?.role === "assistant" && `${last.provider}/${last.model}`).toBe("probe/opus");
			expect(JSON.stringify(last)).toContain("opus answered");

			await session.sendUserMessage("third turn");
			const third = session.agent.state.messages.findLast(message => message.role === "assistant");
			expect(third?.role === "assistant" && `${third.provider}/${third.model}`).toBe("probe/opus");
			expect(sent("agy2", "session/prompt")).toHaveLength(2);
			expect(entries().some(entry => entry.login === "agy1")).toBe(false);
			console.log("agy smoke: verbatim prompts, AGY_ACCOUNT only, eval-only MCP, and quota/held fallback to another model (never another account) passed");
		} finally {
			router.stop(true);
		}
	}, 90000);
});
