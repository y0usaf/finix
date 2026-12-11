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

const ACCOUNTS = process.env.FINIX_OMP_AGY_ACCOUNTS!;
const dirsOf = (owner: string) => ACCOUNTS.split(",").map(account => `${account}:${account}-${owner}`).join(",");
const KEYS = ["PATH", "XDG_RUNTIME_DIR", "OMP_BOARD_SOCK", "OMP_BOARD_TOKEN", "AUTH_ROUTER_SOCKET", "AGY_BIN", "PI_AGY_ACCOUNTS", "PI_AGY_DIRS", "PI_AGY_WORK", "PI_AGY_BOT", "PI_AGY_MCP_RELAY", "OPTCHAT_DIR", "GEMINI_API_KEY", "OMP_BOT_NAME"];

describe("finix agy extension behind agy-guard", () => {
	let tempDir: string;
	const authStorages: AuthStorage[] = [];
	const sessions: AgentSession[] = [];
	const savedEnv: Record<string, string | undefined> = {};

	beforeEach(() => {
		tempDir = path.join(os.tmpdir(), `finix-agy-smoke-${Snowflake.next()}`);
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		fs.rmSync(root, { recursive: true, force: true });
		for (const login of ["agy2", "agy1"]) {
			fs.mkdirSync(path.join(root, login, "antigravity-cli"), { recursive: true });
			fs.writeFileSync(path.join(root, login, "antigravity-cli", "antigravity-oauth-token"), JSON.stringify({ token: { access_token: `acc-${login}`, refresh_token: `ref-${login}` } }), { mode: 0o600 });
		}
		for (const [name, identity] of [
			["agy2-smoketest", process.env.FINIX_OMP_AGY_IDENTITY!],
			["agy1-smoketest", process.env.FINIX_OMP_AGY_IDENTITY!],
			["agy2-smokepeer", process.env.FINIX_OMP_AGY_PEER_IDENTITY!],
			["agy1-smokepeer", process.env.FINIX_OMP_AGY_PEER_IDENTITY!],
		]) {
			const dir = path.join(root, name);
			fs.mkdirSync(dir, { recursive: true });
			fs.symlinkSync(identity, path.join(dir, "GEMINI.md"));
		}
		for (const name of fs.readdirSync(process.env.HOME!)) if (name.startsWith("fake-agy.")) fs.rmSync(path.join(process.env.HOME!, name), { recursive: true, force: true });
		fs.mkdirSync(path.join(tempDir, "run"), { recursive: true, mode: 0o700 });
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

	it("runs a switched bot on its own account: verbatim turns, identity only in its Nix-placed file, board over MCP, OptChat tail, quota -> other model", async () => {
		const log = path.join(process.env.HOME!, "fake-agy.log");
		fs.rmSync(log, { force: true });
		fs.rmSync(path.join(process.env.HOME!, "fake-agy.count"), { force: true });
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
						reply = login ? { ok: true, login, acp_dir: path.join(process.env.HOME!, ".local/share/omp/antigravity-acp", login) } : { ok: true, http_status: 429, retry_ms: 3_600_000, login_id: "" };
					}
					socket.write(`${JSON.stringify(reply)}\n`);
				},
			},
		});
		const anthropicBodies: { tools?: { name: string; defer_loading?: boolean }[]; messages?: unknown[] }[] = [];
		const anthropicProblems: string[] = [];
		type Block = { type: string; id?: string; tool_use_id?: string; signature?: string; thinking?: string };
		const blocks = (message: { content: unknown }): Block[] => (Array.isArray(message.content) ? (message.content as Block[]) : [{ type: "text" }]);
		const anthropicProblem = (body: { tools?: { defer_loading?: boolean }[]; messages?: { role: string; content: unknown }[] }): string | undefined => {
			if (!(body.tools ?? []).some(tool => tool.defer_loading !== true)) return "At least one tool must have defer_loading=false. All tools cannot be deferred.";
			const messages = (body.messages ?? []).filter(message => message.role !== "system");
			if (messages[0]?.role !== "user") return "the first message must be the user's";
			for (let index = 0; index < messages.length; index++) {
				const message = messages[index];
				if (index > 0 && messages[index - 1].role === message.role && message.role === "assistant") return `two assistant messages in a row at ${index}`;
				for (const block of blocks(message)) {
					if ((block.type === "thinking" || block.type === "redacted_thinking") && message.role === "assistant" && !block.signature && block.type === "thinking") return `unsigned thinking block at ${index}`;
				}
				const uses = message.role === "assistant" ? blocks(message).filter(block => block.type === "tool_use").map(block => block.id) : [];
				const next = messages[index + 1];
				const results = next?.role === "user" ? blocks(next).filter(block => block.type === "tool_result").map(block => block.tool_use_id) : [];
				for (const id of uses) if (!results.includes(id)) return `tool_use ${id} at ${index} has no tool_result right after it`;
				if (message.role === "user" && index > 0) {
					const before = messages[index - 1];
					const used = before.role === "assistant" ? blocks(before).filter(block => block.type === "tool_use").map(block => block.id) : [];
					for (const block of blocks(message)) if (block.type === "tool_result" && !used.includes(block.tool_use_id)) return `tool_result ${block.tool_use_id} at ${index} answers no tool_use right before it`;
				}
			}
			return undefined;
		};
		const sse = (events: Record<string, unknown>[]) => events.map(event => `event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`).join("");
		const anthropic = Bun.serve({
			port: 0,
			hostname: "127.0.0.1",
			fetch: async request => {
				if (!new URL(request.url).pathname.endsWith("/messages")) return new Response("not found", { status: 404 });
				const body = await request.json();
				anthropicBodies.push(body);
				const problem = anthropicProblem(body);
				if (problem) {
					anthropicProblems.push(problem);
					return Response.json({ type: "error", error: { type: "invalid_request_error", message: problem } }, { status: 400 });
				}
				return new Response(
					sse([
						{ type: "message_start", message: { id: "msg_smoke", type: "message", role: "assistant", model: "claude-opus-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } } },
						{ type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
						{ type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "opus answered" } },
						{ type: "content_block_stop", index: 0 },
						{ type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 2 } },
						{ type: "message_stop" },
					]),
					{ headers: { "content-type": "text/event-stream" } },
				);
			},
		});
		fs.writeFileSync(path.join(tempDir, "models.yml"), `providers:\n  anthropic:\n    baseUrl: http://127.0.0.1:${anthropic.port}\n    apiKey: sk-ant-oat01-smoke\n`);
		const bin = path.join(tempDir, "bin");
		fs.mkdirSync(bin);
		const optchat = path.join(tempDir, "optchat");
		Object.assign(process.env, {
			PATH: `${bin}:${process.env.PATH}`,
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: routerPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
			OPTCHAT_DIR: optchat,
			GEMINI_API_KEY: "must-not-leak",
		});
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
					retry: { fallbackChains: { default: ["anthropic/claude-opus-5-5"] }, fallbackOn: "usage-limit" },
				}),
				sessionManager: SessionManager.inMemory(tempDir),
				disableExtensionDiscovery: true,
				additionalExtensionPaths: [process.env.FINIX_OMP_AGY_EXT!, process.env.FINIX_OMP_MSG_TIMESTAMPS!, process.env.FINIX_OMP_AGY_PROBE!, process.env.FINIX_OMP_TOOLS_EXT!],
				modelPattern: "agy/gemini-4-neon",
				contextFiles: [],
				promptTemplates: [],
				slashCommands: [],
				enableMCP: false,
				enableLsp: false,
				skipPythonPreflight: true,
				rules: [],
				preloadedCustomToolPaths: [],
				toolNames: ["read", "eval", "board_read", "probe_echo"],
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
			const A = "agy2-smoketest";
			const spawns = entries().filter(entry => entry.ev === "spawn");
			const probe = (globalThis as unknown as { agyProbe: { runs: number; board: number; fallback: string[] } }).agyProbe;
			const messages = session.agent.state.messages;
			const assistant = messages.findLast(message => message.role === "assistant");
			const identity = fs.readFileSync(process.env.FINIX_OMP_AGY_IDENTITY!, "utf8").trim();

			console.log(`agy smoke: session/new as sent through agy-guard: ${sent(A, "session/new")[0]?.line}`);
			console.log(`agy smoke: first session/prompt as sent through agy-guard: ${sent(A, "session/prompt")[0]?.line}`);
			expect(spawns.map(entry => entry.login)).toEqual([A]);
			expect(spawns[0].token).toBe(fs.readFileSync(path.join(process.env.HOME!, ".local/share/omp/antigravity-acp/agy2/antigravity-cli/antigravity-oauth-token"), "utf8"));
			expect(spawns[0].argv).toContain("--dangerously-skip-permissions");
			expect(spawns[0].argv.some((arg: string) => arg.includes("ide-mcp"))).toBe(false);
			expect(spawns[0].env).not.toContain("GEMINI_API_KEY");
			expect(asked.map(request => request.only)).toEqual(["antigravity-acp:agy2"]);
			const opened = sent(A, "session/new").map(entry => JSON.parse(entry.line).params);
			expect(opened).toHaveLength(1);
			expect(opened[0].cwd).toBe(tempDir);
			expect(opened[0].mcpServers).toEqual([{ name: "omp", command: process.env.FINIX_OMP_AGY_RELAY, args: [expect.stringMatching(/\/agy-omp-[\w-]+\/mcp\.sock$/)], env: [] }]);
			expect(sent(A, "session/prompt").map(entry => JSON.parse(entry.line).params)).toEqual([{ sessionId: "fake-agy2-smoketest", prompt: [{ type: "text", text: "hello agy" }] }]);
			expect(entries().some(entry => entry.ev === "line" && entry.line.includes(identity.slice(0, 40)))).toBe(false);
			const mcp = entries().filter(entry => entry.ev === "mcp");
			expect(mcp).toEqual([{ login: A, ev: "mcp", tools: ["board_read", "session_history"], result: "post 42: Lloyd asks Wren for the next story beat", refused: "Unknown tool" }]);
			expect(probe.board).toBe(1);
			expect(probe.runs).toBe(0);
			expect(JSON.stringify(assistant)).toContain("done: post 42");
			const archived = fs
				.readFileSync(path.join(optchat, "log", `${session.sessionManager.getSessionId()}.agy.jsonl`), "utf8")
				.trim()
				.split("\n")
				.map(line => JSON.parse(line));
			console.log(`agy smoke: OptChat tail wrote ${JSON.stringify(archived.map(row => row.text))}`);
			expect(archived.map(row => [row.kind, row.name, row.text])).toEqual([
				["work", "SmokeTest", 'agy called board_read {"id":"42"}'],
				["work", "SmokeTest", "agy tool board_read returned: post 42: Lloyd asks Wren for the next story beat"],
				["work", "SmokeTest", "agy ran run_command"],
			]);

			const side = streamSimple(session.model!, { messages: [{ role: "user", content: "side", timestamp: Date.now() }] }, { sessionId: "not-a-main-session" });
			expect((await side.result()).errorMessage).toContain("only runs Google's own agent");
			const midTurn = await streamSimple(
				session.model!,
				{ messages: messages.filter(message => message.role !== "assistant" || message === assistant).slice(0, 3) },
				{ sessionId: session.sessionManager.getSessionId(), loadCursorExecHandlers: async () => ({}), cursorOnToolResult: async () => undefined } as never,
			).result();
			expect(midTurn.errorMessage).toContain("not a turn in progress");
			expect(AIError.is(midTurn.errorId, AIError.Flag.Safeguard)).toBe(true);
			expect(AIError.is(midTurn.errorId, AIError.Flag.UsageLimit)).toBe(false);

			const stub = [
				'<board-mention from="board">',
				"1 mention(s) from other bots are waiting on the board.",
				"- 01M9JBNNZXPPQ7P1QC5P6EH9MZ from Robert in wren/pilot (hop 1)",
				"Read a body with board_read id=<id> before acting. They are acked automatically when this turn ends.",
				"</board-mention>",
			].join("\n");
			const settle = async (customType: string) => {
				for (let tries = 0; tries < 200; tries++) {
					const messages = session.agent.state.messages;
					const at = messages.findLastIndex(message => message.role === "custom" && (message as { customType?: string }).customType === customType);
					if (at >= 0 && messages.slice(at + 1).some(message => message.role === "assistant") && !session.isStreaming) return;
					await Bun.sleep(25);
				}
				throw new Error(`no answer to the ${customType} message`);
			};
			const advisory = '<advisory severity="concern" guidance="weigh, don\'t blindly obey">\nAdvisor: check the facts rule before the next beat.\n</advisory>';
			expect(await session.sendCustomMessage({ customType: "advisor", content: advisory, display: true, attribution: "agent" }, { triggerTurn: true, deliverAs: "steer" })).toBe(false);
			await session.waitForIdle();
			expect(asked).toHaveLength(1);
			expect(anthropicBodies).toEqual([]);
			expect(sent(A, "session/prompt")).toHaveLength(1);
			await session.sendUserMessage("second user turn");
			expect(session.agent.state.messages.findLast(message => message.role === "assistant")).toMatchObject({ provider: "agy", model: "gemini-4-neon", stopReason: "stop" });
			expect(sent(A, "session/prompt")).toHaveLength(2);
			(probe as unknown as { wake: (customType: string, text: string) => void }).wake("async-result", "Helper finished.");
			await settle("async-result");
			await session.waitForIdle();
			const helperTurn = session.agent.state.messages.findLast(message => message.role === "assistant");
			expect(helperTurn?.role === "assistant" && `${helperTurn.provider}/${helperTurn.model}`).toBe("anthropic/claude-opus-5-5");
			expect(sent(A, "session/prompt")).toHaveLength(2);
			(probe as unknown as { mention: (text: string) => void }).mention(stub);
			await settle("board-mention");
			await session.waitForIdle();
			const mentioned = session.agent.state.messages.findLast(message => message.role === "assistant");
			console.log("agy smoke: after the board mention,", session.model?.provider, JSON.stringify(session.agent.state.messages.slice(-4).map(m => [m.role, (m as { provider?: string }).provider, (m as { stopReason?: string }).stopReason, (m as { errorMessage?: string }).errorMessage])));
			const promptsAfterMention = sent(A, "session/prompt").map(entry => JSON.parse(entry.line).params.prompt);
			expect(promptsAfterMention[0]).toEqual([{ type: "text", text: "hello agy" }]);
			expect(promptsAfterMention[1]).toEqual([{ type: "text", text: "second user turn" }]);
			expect(promptsAfterMention[2]).toHaveLength(1);
			expect(promptsAfterMention[2][0].text).toContain("Provider context handoff (delta_since_target_last_seen)");
			expect(promptsAfterMention[2][0].text).toContain("Helper finished.");
			expect(promptsAfterMention[2][0].text).toContain("opus answered");
			expect(promptsAfterMention[2][0].text).not.toContain("hello agy");
			expect(promptsAfterMention[2][0].text.endsWith(`\n\nUser message:\n${stub}`)).toBe(true);
			expect(mentioned?.role === "assistant" && `${mentioned.provider}/${mentioned.model}`).toBe("agy/gemini-4-neon");
			expect(JSON.stringify(mentioned)).toContain("board answered");

			await session.sendUserMessage("third turn");
			const crashed = session.agent.state.messages.findLast(message => message.role === "assistant");
			expect(crashed?.role === "assistant" && `${crashed.provider}/${crashed.model}`).toBe("anthropic/claude-opus-5-5");
			expect(cooled.has("antigravity-acp:agy2")).toBe(false);
			const boardReadsBefore = probe.board;
			await session.sendUserMessage("fourth turn");
			const stopped = session.agent.state.messages.findLast(message => message.role === "assistant");
			expect(stopped?.role === "assistant" && `${stopped.provider}/${stopped.model}`).toBe("agy/gemini-4-neon");
			expect(stopped?.role === "assistant" && stopped.stopReason).toBe("stop");
			expect(stopped?.role === "assistant" && stopped.content.some(block => block.type === "toolCall" && block.name === "board_read")).toBe(true);
			expect(JSON.stringify(stopped)).toContain("agy stopped after running tools in this turn");
			expect(probe.board).toBe(boardReadsBefore + 1);
			expect(anthropicBodies.filter(body => JSON.stringify(body).includes("fourth turn"))).toEqual([]);
			console.log(`agy smoke: agy crashed after board_read; the turn ended on agy: ${JSON.stringify(stopped?.role === "assistant" ? stopped.content.map(block => block.type) : [])}`);
			await session.sendUserMessage("fifth turn");
			const builtin = session.agent.state.messages.findLast(message => message.role === "assistant");
			expect(builtin?.role === "assistant" && `${builtin.provider}/${builtin.model}`).toBe("agy/gemini-4-neon");
			expect(builtin?.role === "assistant" && builtin.stopReason).toBe("stop");
			expect(JSON.stringify(builtin)).toContain("agy stopped after running tools in this turn");
			expect(anthropicBodies.filter(body => JSON.stringify(body).includes("fifth turn"))).toEqual([]);
			const shim = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp/agy2-smoketest/antigravity-cli/bin/agentapi");
			console.log(`agy smoke: agy ran its own run_command, wrote ${JSON.stringify(fs.readFileSync(shim, "utf8"))}, then crashed; the turn ended on agy`);
			await session.sendUserMessage("sixth turn");
			const last = session.agent.state.messages.findLast(message => message.role === "assistant");
			const allPrompts = sent(A, "session/prompt").map(entry => JSON.parse(entry.line).params.prompt);
			expect(allPrompts).toHaveLength(7);
			expect(allPrompts[0]).toEqual([{ type: "text", text: "hello agy" }]);
			expect(allPrompts[1]).toEqual([{ type: "text", text: "second user turn" }]);
			expect(allPrompts[2][0].text.endsWith(`\n\nUser message:\n${stub}`)).toBe(true);
			expect(allPrompts[3]).toEqual([{ type: "text", text: "third turn" }]);
			expect(allPrompts[4][0].text).toContain("Provider context handoff (delta_since_target_last_seen)");
			expect(allPrompts[4][0].text).toContain("third turn");
			expect(allPrompts[4][0].text.endsWith("\n\nUser message:\nfourth turn")).toBe(true);
			expect(allPrompts[5][0].text.endsWith("\n\nUser message:\nfifth turn")).toBe(true);
			expect(allPrompts[6][0].text.endsWith("\n\nUser message:\nsixth turn")).toBe(true);
			expect(sent(A, "session/new")).toHaveLength(1);
			expect(sent(A, "session/load").map(entry => JSON.parse(entry.line).params.sessionId)).toEqual(["fake-agy2-smoketest", "fake-agy2-smoketest", "fake-agy2-smoketest"]);
			expect(entries().filter(entry => entry.ev === "loaded").map(entry => entry.replayed)).toEqual([3, 3, 3]);
			for (const message of [stopped, builtin]) expect(JSON.stringify(message)).not.toContain("board answered");
			console.log("agy smoke: each agy restart after a crash resumed fake-agy2-smoketest with session/load; its replayed history stayed out of the new turns");
			const sidecars = entries().find(entry => entry.ev === "sidecars");
			console.log(`agy smoke: agy's own SQLite files after its first turn: ${JSON.stringify(sidecars?.files)}`);
			expect(sidecars?.files).toEqual(["conversation_summaries.db", "conversation_summaries.db-shm", "conversation_summaries.db-wal"]);
			expect(cooled.has("antigravity-acp:agy2")).toBe(true);
			expect(entries().some(entry => String(entry.login).startsWith("agy1"))).toBe(false);
			expect(asked.every(request => request.only === "antigravity-acp:agy2")).toBe(true);
			console.log(`agy smoke: Opus fallback request tools ${JSON.stringify(anthropicBodies.map(body => (body.tools ?? []).map(tool => [tool.name, tool.defer_loading === true])))}`);
			expect(anthropicProblems).toEqual([]);
			expect(anthropicBodies.length).toBeGreaterThan(1);
			for (const body of anthropicBodies) expect((body.tools ?? []).some(tool => tool.defer_loading !== true)).toBe(true);
			expect(last?.role === "assistant" && `${last.provider}/${last.model}`).toBe("anthropic/claude-opus-5-5");
			expect(JSON.stringify(last)).toContain("opus answered");
			console.log("agy smoke: verbatim user and board-mention turns stay on agy, advisor wake skipped, non-own custom turn -> Opus -> board mention back on agy (after agy wrote its WAL sidecars), crash after text -> Opus, crash after an omp tool call or agy's own run_command -> turn ends on agy, agentapi shim accepted, then a valid Opus turn, identity only in its Nix-placed file, omp MCP relay with board_read only, OptChat tail, agy2 only, Google 429 -> a valid Anthropic Opus request passed");
		} finally {
			router.stop(true);
			anthropic.stop(true);
		}
	}, 90000);

	it("delivers a board mention once when agy refuses it and Opus answers", async () => {
		const log = path.join(process.env.HOME!, "fake-agy.log");
		const refuse = path.join(process.env.HOME!, "fake-agy.refuse");
		fs.rmSync(log, { force: true });
		fs.writeFileSync(refuse, "");
		const mention = { seq: 856, id: "01M9JFWKCK8AMC9B27QKQXHFDP", author: "Robert", topic: "wren/pilot", hop: 1, chain_cap: false };
		const board = { pulls: 0, delivered: 0, acked: [] as number[] };
		const boardPath = path.join(tempDir, "board.sock");
		const boardServer = Bun.listen<{ buffer: string }>({
			unix: boardPath,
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
					if (request.op === "wake" && request.action === "pull") {
						board.pulls++;
						const pending = board.acked.includes(mention.seq) ? [] : [mention];
						board.delivered += pending.length;
						reply = { ok: true, mentions: pending };
					} else if (request.op === "wake" && request.action === "ack") {
						board.acked.push(...(request.seqs as number[]));
					} else if (request.op === "read") reply = { ok: true, posts: [{ id: mention.id, body: "Wren: re-review request." }] };
					socket.write(`${JSON.stringify(reply)}\n`);
				},
			},
		});
		const anthropic = Bun.serve({
			port: 0,
			hostname: "127.0.0.1",
			fetch: () =>
				new Response(
					[
						{ type: "message_start", message: { id: "msg_board", type: "message", role: "assistant", model: "claude-opus-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } } },
						{ type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
						{ type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "opus answered the mention" } },
						{ type: "content_block_stop", index: 0 },
						{ type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 2 } },
						{ type: "message_stop" },
					]
						.map(event => `event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`)
						.join(""),
					{ headers: { "content-type": "text/event-stream" } },
				),
		});
		fs.writeFileSync(path.join(tempDir, "models.yml"), `providers:\n  anthropic:\n    baseUrl: http://127.0.0.1:${anthropic.port}\n    apiKey: sk-ant-oat01-smoke\n`);
		const routerPath = path.join(tempDir, "router.sock");
		const router = Bun.listen<{ buffer: string }>({
			unix: routerPath,
			socket: {
				open: socket => {
					socket.data = { buffer: "" };
				},
				data: (socket, chunk) => {
					socket.data.buffer += new TextDecoder().decode(chunk);
					if (!socket.data.buffer.includes("\n")) return;
					socket.write(`${JSON.stringify({ ok: true, login: "agy2", acp_dir: path.join(process.env.HOME!, ".local/share/omp/antigravity-acp/agy2") })}\n`);
				},
			},
		});
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: routerPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
			OMP_BOARD_SOCK: boardPath,
			OMP_BOARD_TOKEN: "smoke",
		});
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
					retry: { fallbackChains: { default: ["anthropic/claude-opus-5-5"] }, fallbackOn: "usage-limit" },
				}),
				sessionManager: SessionManager.inMemory(tempDir),
				disableExtensionDiscovery: true,
				additionalExtensionPaths: [process.env.FINIX_OMP_AGY_EXT!, process.env.FINIX_OMP_BOARD_EXT!, process.env.FINIX_OMP_TOOLS_EXT!],
				modelPattern: "agy/gemini-4-neon",
				contextFiles: [],
				promptTemplates: [],
				slashCommands: [],
				enableMCP: false,
				enableLsp: false,
				skipPythonPreflight: true,
				rules: [],
				preloadedCustomToolPaths: [],
				toolNames: ["read", "eval", "board_read"],
				hasUI: false,
			});
			sessions.push(session);
			expect(extensionsResult.errors).toEqual([]);
			await initializeExtensions(session, { reportSendError: () => {}, reportRuntimeError: () => {} });
			for (let tries = 0; tries < 400 && !(board.acked.length > 0 && !session.isStreaming); tries++) await Bun.sleep(50);
			await Bun.sleep(7000);
			await session.waitForIdle();
			const messages = session.agent.state.messages;
			const mentions = messages.filter(message => message.role === "custom" && (message as { customType?: string }).customType === "board-mention");
			const spawns = fs.existsSync(log) ? fs.readFileSync(log, "utf8").trim().split("\n").map(line => JSON.parse(line)).filter(entry => entry.ev === "spawn") : [];
			const answers = messages.filter(message => message.role === "assistant").map(message => (message as { provider: string; stopReason: string }).provider + ":" + (message as { stopReason: string }).stopReason);
			console.log(`agy smoke: board mention seq 856 delivered ${mentions.length}x (board pulls ${board.pulls}, acked ${JSON.stringify(board.acked)}), agy spawned ${spawns.length}x, answers ${JSON.stringify(answers)}`);
			expect(mentions).toHaveLength(1);
			expect(board.delivered).toBe(1);
			expect(board.acked).toEqual([856]);
			expect(spawns).toHaveLength(1);
			expect(answers.at(-1)).toBe("anthropic:stop");
		} finally {
			fs.rmSync(refuse, { force: true });
			router.stop(true);
			boardServer.stop(true);
			anthropic.stop(true);
			delete process.env.OMP_BOARD_SOCK;
			delete process.env.OMP_BOARD_TOKEN;
		}
	}, 90000);

	
	it("keeps agy's conversation across an agy restart with session/load, and says so when agy's context restarts", async () => {
		const log = path.join(process.env.HOME!, "fake-agy.log");
		const account = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp/agy2-smoketest");
		const login = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp/agy2");
		fs.rmSync(log, { force: true });
		fs.writeFileSync(path.join(process.env.HOME!, "fake-agy.recall"), "");
		const anthropic = Bun.serve({
			port: 0,
			hostname: "127.0.0.1",
			fetch: () =>
				new Response(
					[
						{ type: "message_start", message: { id: "msg_load", type: "message", role: "assistant", model: "claude-opus-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } } },
						{ type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
						{ type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "opus answered" } },
						{ type: "content_block_stop", index: 0 },
						{ type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 2 } },
						{ type: "message_stop" },
					]
						.map(event => `event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`)
						.join(""),
					{ headers: { "content-type": "text/event-stream" } },
				),
		});
		fs.writeFileSync(path.join(tempDir, "models.yml"), `providers:\n  anthropic:\n    baseUrl: http://127.0.0.1:${anthropic.port}\n    apiKey: sk-ant-oat01-smoke\n`);
		const routerPath = path.join(tempDir, "router.sock");
		const router = Bun.listen<{ buffer: string }>({
			unix: routerPath,
			socket: {
				open: socket => {
					socket.data = { buffer: "" };
				},
				data: (socket, chunk) => {
					socket.data.buffer += new TextDecoder().decode(chunk);
					if (!socket.data.buffer.includes("\n")) return;
					socket.data.buffer = "";
					socket.write(`${JSON.stringify({ ok: true, login: "agy2", acp_dir: login })}\n`);
				},
			},
		});
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: routerPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
		});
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
					retry: { fallbackChains: { default: ["anthropic/claude-opus-5-5"] }, fallbackOn: "usage-limit" },
				}),
				sessionManager: SessionManager.inMemory(tempDir),
				disableExtensionDiscovery: true,
				additionalExtensionPaths: [process.env.FINIX_OMP_AGY_EXT!, process.env.FINIX_OMP_TOOLS_EXT!],
				modelPattern: "agy/gemini-4-neon",
				contextFiles: [],
				promptTemplates: [],
				slashCommands: [],
				enableMCP: false,
				enableLsp: false,
				skipPythonPreflight: true,
				rules: [],
				preloadedCustomToolPaths: [],
				toolNames: ["read", "eval", "board_read"],
				hasUI: false,
			});
			sessions.push(session);
			expect(extensionsResult.errors).toEqual([]);
			await initializeExtensions(session, { reportSendError: () => {}, reportRuntimeError: () => {} });
			const entries = () => fs.readFileSync(log, "utf8").trim().split("\n").map(line => JSON.parse(line));
			const sent = (method: string) => entries().filter(entry => entry.ev === "line" && JSON.parse(entry.line).method === method).map(entry => JSON.parse(entry.line).params);
			const spawns = () => entries().filter(entry => entry.ev === "spawn");
			const answer = () => {
				const message = session.agent.state.messages.findLast(message => message.role === "assistant");
				expect(message?.role === "assistant" && `${message.provider}/${message.model}`).toBe("agy/gemini-4-neon");
				return message?.role === "assistant" ? message.content.flatMap(block => (block.type === "text" ? [block.text] : [])).join("") : "";
			};
			const killAgy = async () => {
				const { pid, guard } = spawns().at(-1);
				process.kill(pid, "SIGKILL");
				for (let tries = 0; tries < 200 && fs.existsSync(`/proc/${guard}`) && !fs.readFileSync(`/proc/${guard}/stat`, "utf8").includes(") Z "); tries++) await Bun.sleep(25);
				await Bun.sleep(300);
			};

			await session.sendUserMessage("the cat is called Rudo");
			expect(answer()).toBe("recall: the cat is called Rudo");
			expect(sent("session/prompt").map(params => params.sessionId)).toEqual(["fake-agy2-smoketest"]);
			expect(fs.readFileSync(`${account}.sessions`, "utf8").trim().split("\n").map(line => JSON.parse(line))).toEqual([{ sessionId: "fake-agy2-smoketest", geminiDir: fs.realpathSync(account) }]);
			expect((fs.statSync(`${account}.sessions`).mode & 0o777).toString(8)).toBe("600");

			await killAgy();
			await session.sendUserMessage("what is the cat called?");
			expect(spawns()).toHaveLength(2);
			expect(sent("session/new")).toHaveLength(1);
			expect(sent("session/load").map(params => params.sessionId)).toEqual(["fake-agy2-smoketest"]);
			expect(entries().filter(entry => entry.ev === "loaded")).toEqual([{ login: "agy2-smoketest", ev: "loaded", sessionId: "fake-agy2-smoketest", replayed: 1 }]);
			const kept = answer();
			console.log(`agy smoke: after agy was killed, session/load kept the conversation: ${JSON.stringify(kept)}`);
			expect(kept).toBe("recall: the cat is called Rudo | what is the cat called?");
			expect(JSON.stringify(session.agent.state.messages.filter(message => message.role === "assistant").map(message => (message as { content: { type: string; text?: string }[] }).content.map(block => block.text ?? "").join("")))).toBe(
				JSON.stringify(["recall: the cat is called Rudo", "recall: the cat is called Rudo | what is the cat called?"]),
			);
			expect(sent("session/prompt").map(params => [params.sessionId, params.prompt])).toEqual([
				["fake-agy2-smoketest", [{ type: "text", text: "the cat is called Rudo" }]],
				["fake-agy2-smoketest", [{ type: "text", text: "what is the cat called?" }]],
			]);

			fs.rmSync(`${account}.sessions`);
			await killAgy();
			await session.sendUserMessage("and the dog?");
			const restarted = answer();
			console.log(`agy smoke: a session agy-guard never recorded was refused and restarted: ${JSON.stringify(restarted)}`);
			expect(spawns()).toHaveLength(4);
			expect(sent("session/load").map(params => params.sessionId)).toEqual(["fake-agy2-smoketest"]);
			expect(sent("session/new")).toHaveLength(2);
			expect(restarted).toContain("[agy's context restarted: Antigravity could not resume its earlier conversation, so this turn starts a fresh one.]\n\nrecall: Provider context handoff (full_thread_summary)");
			expect(restarted).toContain("the cat is called Rudo");
			expect(restarted).toContain("what is the cat called?");
			expect(restarted).toContain("\n\nUser message:\nand the dog?");
			const restartPrompt = sent("session/prompt").at(-1);
			expect(restartPrompt.sessionId).toBe("fake-agy2-smoketest-2");
			expect(restartPrompt.prompt).toHaveLength(1);
			expect(restartPrompt.prompt[0].text).toContain("Provider context handoff (full_thread_summary)");
			expect(restartPrompt.prompt[0].text.endsWith("\n\nUser message:\nand the dog?")).toBe(true);
			const marks = session.sessionManager
				.getEntries()
				.filter(entry => entry.type === "custom" && entry.customType === "agy-session")
				.map(entry => {
					const data = (entry as { data: { instance: string; sessionId: string; turn: number; handoff?: { strategy: string } } }).data;
					return { instance: data.instance, sessionId: data.sessionId, turn: data.turn, ...(data.handoff ? { strategy: data.handoff.strategy } : {}) };
				});
			expect(marks).toEqual([
				{ instance: "agy2", sessionId: "fake-agy2-smoketest", turn: 0 },
				{ instance: "agy2", sessionId: "fake-agy2-smoketest", turn: 1 },
				{ instance: "agy2", sessionId: "fake-agy2-smoketest", turn: 2 },
				{ instance: "agy2", sessionId: "fake-agy2-smoketest-2", turn: 0 },
				{ instance: "agy2", sessionId: "fake-agy2-smoketest-2", turn: 1, strategy: "full_thread_summary" },
			]);
			expect(JSON.stringify(session.agent.state.messages.filter(message => message.role !== "assistant"))).not.toContain("agy-session");
		} finally {
			fs.rmSync(path.join(process.env.HOME!, "fake-agy.recall"), { force: true });
			router.stop(true);
			anthropic.stop(true);
		}
	}, 90000);

	const accountRouter = (root: string) => {
		const holds = new Map<string, { until: number; disabled: boolean }>();
		const cools: Record<string, unknown>[] = [];
		const replies: Record<string, unknown>[] = [];
		const socketPath = path.join(tempDir, "router.sock");
		const server = Bun.listen<{ buffer: string }>({
			unix: socketPath,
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
					let reply: Record<string, unknown> | undefined;
					if (request.op === "cool") {
						cools.push(request);
						holds.set(String(request.id), { until: Date.now() + Number(request.duration), disabled: request.reason === "disabled" });
						reply = { ok: true };
					} else {
						let wait: number | undefined;
						for (const id of String(request.only).split(",")) {
							const hold = holds.get(id);
							const left = hold ? hold.until - Date.now() : 0;
							if (hold && left > 0 && hold.disabled) {
								reply = { ok: true, http_status: 429, retry_ms: left, login_id: "", reason: "disabled", held_id: id };
								break;
							}
							if (left > 0) {
								wait = Math.min(wait ?? left, left);
								continue;
							}
							const login = id.split(":")[1];
							reply = { ok: true, login, acp_dir: path.join(root, login) };
							break;
						}
						reply ??= { ok: true, http_status: 429, retry_ms: wait, login_id: "" };
						replies.push({ only: request.only, ...reply });
					}
					socket.write(`${JSON.stringify(reply)}\n`);
				},
			},
		});
		return { holds, cools, replies, socketPath, stop: () => server.stop(true) };
	};

	const opusServer = () =>
		Bun.serve({
			port: 0,
			hostname: "127.0.0.1",
			fetch: () =>
				new Response(
					[
						{ type: "message_start", message: { id: "msg_acct", type: "message", role: "assistant", model: "claude-opus-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } } },
						{ type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
						{ type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "opus answered" } },
						{ type: "content_block_stop", index: 0 },
						{ type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 2 } },
						{ type: "message_stop" },
					]
						.map(event => `event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`)
						.join(""),
					{ headers: { "content-type": "text/event-stream" } },
				),
		});

	const botSession = async (anthropicPort: number, cwd = tempDir, extraExtensions: string[] = []) => {
		fs.writeFileSync(path.join(tempDir, "models.yml"), `providers:\n  anthropic:\n    baseUrl: http://127.0.0.1:${anthropicPort}\n    apiKey: sk-ant-oat01-smoke\n`);
		const authStorage = createInMemoryAuthStorage();
		authStorages.push(authStorage);
		const { session, extensionsResult } = await createAgentSession({
			cwd,
			agentDir: tempDir,
			authStorage,
			modelRegistry: new ModelRegistry(authStorage, path.join(tempDir, "models.yml")),
			settings: Settings.isolated({
				modelRoles: { default: "agy/gemini-4-neon" },
				retry: { fallbackChains: { default: ["anthropic/claude-opus-5-5"] }, fallbackOn: "usage-limit" },
			}),
			sessionManager: SessionManager.inMemory(cwd),
			disableExtensionDiscovery: true,
			additionalExtensionPaths: [process.env.FINIX_OMP_AGY_EXT!, process.env.FINIX_OMP_TOOLS_EXT!, ...extraExtensions],
			modelPattern: "agy/gemini-4-neon",
			contextFiles: [],
			promptTemplates: [],
			slashCommands: [],
			enableMCP: false,
			enableLsp: false,
			skipPythonPreflight: true,
			rules: [],
			preloadedCustomToolPaths: [],
			toolNames: ["read", "eval"],
			hasUI: false,
		});
		sessions.push(session);
		expect(extensionsResult.errors).toEqual([]);
		await initializeExtensions(session, { reportSendError: () => {}, reportRuntimeError: () => {} });
		const turn = async (text: string) => {
			await session.sendUserMessage(text);
			await session.waitForIdle();
			const last = session.agent.state.messages.findLast(message => message.role === "assistant") as { provider: string; model: string } | undefined;
			return { by: `${last?.provider}/${last?.model}`, said: JSON.stringify(last) };
		};
		return { session, turn };
	};

	const fakeLog = () => {
		const file = path.join(process.env.HOME!, "fake-agy.log");
		return fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim().split("\n").map(line => JSON.parse(line)) : [];
	};
	const closeSession = async (bot: { session: AgentSession }) => {
		sessions.splice(sessions.indexOf(bot.session), 1);
		await bot.session.dispose();
		for (let tries = 0; tries < 400; tries++) {
			const running = fs.readdirSync("/proc").some(pid => {
				try {
					return /^\d+$/.test(pid) && fs.readFileSync(`/proc/${pid}/cmdline`, "utf8").includes("\0acp\0--gemini-dir\0");
				} catch {
					return false;
				}
			});
			if (!running) return;
			await Bun.sleep(25);
		}
		throw new Error("agy did not exit after its session closed");
	};
	const setMode = (dir: string, mode: string) => fs.writeFileSync(path.join(process.env.HOME!, `fake-agy.mode.${dir}`), mode);
	const loginToken = (login: string) => fs.readFileSync(path.join(process.env.HOME!, ".local/share/omp/antigravity-acp", login, "antigravity-cli", "antigravity-oauth-token"), "utf8");

	it("runs only agy2: a usage limit on it -> Opus, never agy1 though its login is on disk, back to agy2 once it clears; a disabled agy2 -> Opus", async () => {
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		const router = accountRouter(root);
		const anthropic = opusServer();
		const optchat = path.join(tempDir, "optchat");
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: router.socketPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
			OPTCHAT_DIR: optchat,
		});
		const agy1 = () => fakeLog().filter(entry => String(entry.login).startsWith("agy1"));
		try {
			expect(fs.existsSync(path.join(root, "agy1", "antigravity-cli", "antigravity-oauth-token"))).toBe(true);
			const first = await botSession(anthropic.port);
			setMode("agy2-smoketest", "quota:1s");
			setMode("agy1-smoketest", "ok");
			expect((await first.turn("one")).by).toBe("anthropic/claude-opus-5-5");
			expect(router.cools.map(cool => [cool.id, cool.model, cool.status, cool.duration, cool.reason])).toEqual([["antigravity-acp:agy2", "gemini-4-neon", 429, "1000", undefined]]);
			router.holds.set("antigravity-acp:agy2", { until: Date.now() + 15 * 60_000, disabled: false });
			const before = fakeLog().filter(entry => entry.ev === "spawn").length;
			expect((await first.turn("two")).by).toBe("anthropic/claude-opus-5-5");
			expect(fakeLog().filter(entry => entry.ev === "spawn").length).toBe(before);
			expect(router.replies.at(-1)).toMatchObject({ only: "antigravity-acp:agy2", http_status: 429, login_id: "" });
			router.holds.clear();
			setMode("agy2-smoketest", "ok");
			const third = await first.turn("three");
			expect(third.by).toBe("agy/gemini-4-neon");
			expect(third.said).toContain("agy2-smoketest answered");
			const spawned = fakeLog().filter(entry => entry.ev === "spawn");
			expect(spawned.length).toBeGreaterThan(0);
			for (const spawn of spawned) {
				expect(spawn.login).toBe("agy2-smoketest");
				expect(spawn.token).toBe(loginToken("agy2"));
			}
			expect(router.replies.every(reply => reply.only === "antigravity-acp:agy2")).toBe(true);
			expect(agy1()).toEqual([]);
			console.log(`agy smoke: accounts ${JSON.stringify(router.replies.map(reply => reply.login ?? `held ${reply.reason ?? "usage-limit"}`))}`);

			router.holds.clear();
			router.cools.length = 0;
			await closeSession(first);
			const second = await botSession(anthropic.port);
			setMode("agy2-smoketest", "disabled");
			expect((await second.turn("banned?")).by).toBe("anthropic/claude-opus-5-5");
			expect(router.cools.map(cool => [cool.id, cool.model, cool.duration, cool.reason])).toEqual([["antigravity-acp:agy2", "", String(24 * 3600 * 1000), "disabled"]]);
			expect((await second.turn("still?")).by).toBe("anthropic/claude-opus-5-5");
			const loud = fs.readFileSync(path.join(optchat, "log", `${second.session.sessionManager.getSessionId()}.agy.jsonl`), "utf8");
			expect(loud).toContain("Google account agy2 is DISABLED");
			router.holds.clear();
			setMode("agy2-smoketest", "ok");
			expect((await second.turn("forgiven")).said).toContain("agy2-smoketest answered");
			router.holds.set("antigravity-acp:agy2", { until: Date.now() + 24 * 3600 * 1000, disabled: true });
			expect((await second.turn("banned again")).by).toBe("anthropic/claude-opus-5-5");

			await closeSession(second);
			const third3 = await botSession(anthropic.port);
			expect((await third3.turn("after the ban")).by).toBe("anthropic/claude-opus-5-5");
			expect(router.replies.at(-1)).toMatchObject({ reason: "disabled", held_id: "antigravity-acp:agy2" });
			expect(router.replies.every(reply => reply.only === "antigravity-acp:agy2")).toBe(true);
			expect(agy1()).toEqual([]);
			console.log(`agy smoke: agy2 limited or disabled kept turns on Opus, agy1 never asked for or spawned; cool sent ${JSON.stringify(router.cools)}`);
		} finally {
			router.stop();
			anthropic.stop(true);
		}
	}, 120000);

	it("runs two bots on agy2 at once, each in its own dir with agy2's login, and refuses a second agy in one dir", async () => {
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		const router = accountRouter(root);
		const anthropic = opusServer();
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: router.socketPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
		});
		const peerRun = () => {
			const child = Bun.spawn([process.env.FINIX_OMP_AGY_GUARDED!, "acp", "--gemini-dir", path.join(root, "agy2-smokepeer"), "--disable-telemetry", "--dangerously-skip-permissions"], {
				cwd: tempDir,
				stdin: "pipe",
				stdout: "pipe",
				stderr: "pipe",
				env: { ...process.env, PI_AGY_BOT: "SmokePeer", OMP_BOT_NAME: "SmokePeer", AGY_LOGIN: "agy2" },
			});
			const send = (id: number, method: string, params: Record<string, unknown>) => {
				child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
				void child.stdin.flush();
			};
			return { child, send };
		};
		try {
			const bot = await botSession(anthropic.port);
			setMode("agy2-smoketest", "hold");
			setMode("agy2-smokepeer", "ok");
			const running = bot.turn("long job");
			for (let tries = 0; tries < 400 && !fakeLog().some(entry => entry.ev === "prompt" && entry.login === "agy2-smoketest"); tries++) await Bun.sleep(25);
			const peer = peerRun();
			peer.send(1, "initialize", { protocolVersion: 1, clientCapabilities: {}, clientInfo: { name: "omp" } });
			peer.send(2, "authenticate", { methodId: "oauth-personal" });
			peer.send(3, "session/new", { cwd: tempDir, mcpServers: [] });
			const reader = peer.child.stdout.getReader();
			let out = "";
			for (let tries = 0; tries < 200 && !out.includes('"id":3'); tries++) out += new TextDecoder().decode((await reader.read()).value ?? new Uint8Array());
			const peerSession = /"sessionId":"(fake-agy2-smokepeer[^"]*)"/.exec(out)?.[1];
			peer.send(4, "session/prompt", { sessionId: peerSession, prompt: [{ type: "text", text: "peer job" }] });
			for (let tries = 0; tries < 200 && !out.includes('"id":4'); tries++) out += new TextDecoder().decode((await reader.read()).value ?? new Uint8Array());
			expect(out).toContain("agy2-smokepeer answered");
			const second = Bun.spawnSync([process.env.FINIX_OMP_AGY_GUARDED!, "acp", "--gemini-dir", path.join(root, "agy2-smokepeer"), "--disable-telemetry", "--dangerously-skip-permissions"], {
				cwd: tempDir,
				stdin: new TextEncoder().encode(""),
				env: { ...process.env, PI_AGY_BOT: "SmokePeer", OMP_BOT_NAME: "SmokePeer", AGY_LOGIN: "agy2" },
			});
			expect(second.exitCode).toBe(75);
			fs.writeFileSync(path.join(process.env.HOME!, "fake-agy.release.agy2-smoketest"), "");
			const done = await running;
			peer.child.stdin.end();
			await peer.child.exited;
			expect(done.said).toContain("agy2-smoketest answered");
			const spawns = fakeLog().filter(entry => entry.ev === "spawn");
			expect(spawns.map(entry => entry.login).sort()).toEqual(["agy2-smokepeer", "agy2-smoketest"]);
			for (const spawn of spawns) expect(spawn.token).toBe(loginToken("agy2"));
			expect(fs.existsSync(path.join(root, "agy2-smoketest.lock")) && fs.existsSync(path.join(root, "agy2-smokepeer.lock"))).toBe(true);
			console.log("agy smoke: SmokeTest and SmokePeer ran agy on agy2 at the same time, each in its own dir with agy2's login; a second agy in SmokePeer's dir exited 75");
		} finally {
			router.stop();
			anthropic.stop(true);
		}
	}, 90000);

	it("delivers genuine in-flight steering and ordinary rich-image submissions verbatim", async () => {
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		const router = accountRouter(root);
		const anthropic = opusServer();
		const login = "agy2-smoketest";
		const release = path.join(process.env.HOME!, `fake-agy.release.${login}`);
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: router.socketPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
		});
		try {
			const { session } = await botSession(anthropic.port);
			const image = { type: "image", mimeType: "image/png", data: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a/rkAAAAASUVORK5CYII=" } as const;
			const lookalike = '<system-notice>\nuser-authored, do not strip\n</system-notice>\n\nkeep this too';
			const cases = [
				{ text: "just a steer", images: [], rich: false },
				{ text: lookalike, images: [image], rich: false },
				{ text: "", images: [image], rich: false },
				{ text: lookalike, images: [image], rich: true },
				{ text: "", images: [image], rich: true },
			];
			const prompts = () => fakeLog().filter(entry => entry.ev === "line" && JSON.parse(entry.line).method === "session/prompt").map(entry => JSON.parse(entry.line).params.prompt);
			const observed = [];
			for (const [index, { text, images, rich }] of cases.entries()) {
				fs.rmSync(release, { force: true });
				setMode(login, "hold");
				const start = `held user request ${index}`;
				const before = prompts().length;
				const running = session.sendUserMessage(start);
				try {
					for (let tries = 0; tries < 400 && !fakeLog().some(entry => entry.ev === "prompt" && entry.mode === "hold" && entry.text === start); tries++) await Bun.sleep(25);
					expect(fakeLog().some(entry => entry.ev === "prompt" && entry.mode === "hold" && entry.text === start)).toBe(true);
					expect(session.isStreaming).toBe(true);
					if (rich) {
						await session.prompt(text, { richText: [text, { type: "image", n: 1 }], images, streamingBehavior: "steer" });
					} else {
						await session.sendUserMessage([{ type: "text", text }, ...images], { deliverAs: "steer" });
					}
					expect(session.agent.peekSteeringQueue().at(-1)).toMatchObject({ role: "user", steering: true });
				} finally {
					setMode(login, "ok");
					fs.writeFileSync(release, "");
					await running;
				}
				await session.waitForIdle();
				const last = session.agent.state.messages.findLast(message => message.role === "assistant");
				observed.push([last?.provider, prompts().slice(before + 1), last?.errorMessage ?? null]);
			}
			const expectedImage = { type: "image", mimeType: expect.stringMatching(/^image\//), data: expect.stringMatching(/^[A-Za-z0-9+/=]+$/) };
			for (const text of ["ordinary caption", ""]) {
				const before = prompts().length;
				await session.prompt(text, { richText: [text, { type: "image", n: 1 }], images: [image] });
				await session.waitForIdle();
				const last = session.agent.state.messages.findLast(message => message.role === "assistant");
				observed.push([last?.provider, prompts().slice(before), last?.errorMessage ?? null]);
			}
			expect(observed).toEqual([
				...cases.map(({ text, images }) => ["agy", [[{ type: "text", text }, ...images.map(() => expectedImage)]], null]),
				...["ordinary caption", ""].map(text => ["agy", [[{ type: "text", text }, expectedImage]], null]),
			]);
			expect(router.cools).toEqual([]);
			expect(router.replies.every(reply => reply.only === "antigravity-acp:agy2")).toBe(true);
		} finally {
			router.stop();
			anthropic.stop(true);
		}
	}, 90000);

	it("falls straight back on safeguards, without consulting quota state; Google quota still cools agy2", async () => {
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		const router = accountRouter(root);
		const anthropic = opusServer();
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: router.socketPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
		});
		try {
			const bot = await botSession(anthropic.port, tempDir, [process.env.FINIX_OMP_AGY_PROBE!]);
			const retries: { delayMs: number; errorId?: number; errorMessage: string }[] = [];
			const fallbacks: { from: string; to: string; reason?: string }[] = [];
			bot.session.subscribe(event => {
				if (event.type === "auto_retry_start") retries.push(event);
				if (event.type === "retry_fallback_applied") fallbacks.push(event);
			});
			expect(AIError.is(503, AIError.Flag.Safeguard)).toBe(false);
			delete process.env.PI_AGY_ACCOUNTS;
			expect((await bot.turn("test missing account configuration")).by).toBe("anthropic/claude-opus-5-5");
			expect(fallbacks.at(-1)?.reason).toContain("Antigravity unavailable: PI_AGY_ACCOUNTS names no account");
			expect(router.replies).toEqual([]);
			expect(fakeLog()).toEqual([]);
			process.env.PI_AGY_ACCOUNTS = ACCOUNTS;
			expect((await bot.turn("plant a steering edit")).by).toBe("anthropic/claude-opus-5-5");
			expect(router.replies).toEqual([]);
			expect(fakeLog()).toEqual([]);
			expect(fallbacks.at(-1)).toMatchObject({ from: expect.stringMatching(/^agy\/gemini-4-neon(?::|$)/), to: "anthropic/claude-opus-5-5", reason: expect.stringContaining("Antigravity safeguard: session/prompt text is not the user's own message text, verbatim") });
			const planted = path.join(root, "agy2-smoketest", "unexpected-fixture");
			fs.writeFileSync(planted, "fixture rejected at process startup");
			expect((await bot.turn("test actual guard startup refusal")).by).toBe("anthropic/claude-opus-5-5");
			expect(fallbacks.at(-1)?.reason).toMatch(/Antigravity safeguard: .*unexpected-fixture is not a stock agy file/);
			expect(fakeLog()).toEqual([]);
			expect(router.cools).toEqual([]);
			expect(router.holds.size).toBe(0);
			expect(retries).toHaveLength(3);
			for (const retry of retries) {
				expect(retry.delayMs).toBe(0);
				expect(AIError.is(retry.errorId, AIError.Flag.Safeguard)).toBe(true);
				expect(AIError.is(retry.errorId, AIError.Flag.UsageLimit)).toBe(false);
				expect(retry.errorMessage).not.toMatch(/usage limit reached|retry-after/i);
			}
			fs.rmSync(planted);
			setMode("agy2-smoketest", "ok");
			expect((await bot.turn("healthy after refusal")).by).toBe("agy/gemini-4-neon");
			setMode("agy2-smoketest", "quota:1s");
			expect((await bot.turn("genuine quota")).by).toBe("anthropic/claude-opus-5-5");
			expect(fallbacks.at(-1)?.reason).toContain("Antigravity CLI usage limit reached");
			expect(AIError.is(retries.at(-1)?.errorId, AIError.Flag.UsageLimit)).toBe(true);
			expect(AIError.is(retries.at(-1)?.errorId, AIError.Flag.Safeguard)).toBe(false);
			expect(router.cools).toHaveLength(1);
			expect(router.cools[0]).toMatchObject({ id: "antigravity-acp:agy2", model: "gemini-4-neon", status: 429 });
			expect(router.replies.every(reply => reply.only === "antigravity-acp:agy2")).toBe(true);
			expect(fakeLog().some(entry => String(entry.login).startsWith("agy1"))).toBe(false);
			console.log("agy smoke: missing configuration and verbatim mismatch -> Opus before router access, real guard startup refusal -> Opus without a cooldown, Google quota -> agy2 cooldown and Opus; no agy1");
		} finally {
			router.stop();
			anthropic.stop(true);
		}
	}, 90000);

	it("keeps a bot whose working dir fails agy-guard's workspace check off agy unless agy work dirs are on, then runs its agy in an empty work repo", async () => {
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		const router = accountRouter(root);
		const anthropic = opusServer();
		const ruled = path.join(tempDir, "ruled");
		fs.mkdirSync(ruled, { recursive: true });
		fs.mkdirSync(path.join(ruled, "_agent"), { recursive: true });
		const work = path.join(root, "work", "SmokeTest");
		fs.mkdirSync(path.join(work, ".git"), { recursive: true });
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: router.socketPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
		});
		delete process.env.PI_AGY_WORK;
		const opened = () => fakeLog().filter(entry => entry.ev === "line" && JSON.parse(entry.line).method === "session/new").map(entry => JSON.parse(entry.line).params.cwd);
		try {
			setMode("agy2-smoketest", "ok");
			const off = await botSession(anthropic.port, ruled);
			expect((await off.turn("ruled, work dirs off")).by).toBe("anthropic/claude-opus-5-5");
			const reason = off.session.sessionManager.getEntries().findLast(entry => entry.type === "model_change" && entry.fallback)?.fallback?.reason;
			expect(reason).toMatch(/Antigravity safeguard: .*would feed agy's prompt from its workspace/);
			expect(router.replies).toEqual([]);
			expect(router.cools).toEqual([]);
			expect(fakeLog().filter(entry => entry.ev === "spawn")).toEqual([]);
			process.env.PI_AGY_WORK = "1";
			const on = await botSession(anthropic.port, ruled);
			expect((await on.turn("ruled, work dirs on")).said).toContain("agy2-smoketest answered");
			expect(opened()).toEqual([work]);
			await closeSession(on);
			const clean = await botSession(anthropic.port, tempDir);
			expect((await clean.turn("clean cwd")).said).toContain("agy2-smoketest answered");
			expect(opened()).toEqual([work, tempDir]);
			console.log(`agy smoke: a working dir agy-guard refuses stays off agy with work dirs off, runs agy in ${work} with them on, and a working dir it accepts is kept`);
		} finally {
			router.stop();
			anthropic.stop(true);
		}
	}, 90000);

	it("keeps y0usaf's own interactive sessions on agy2 in their own dir without --dangerously-skip-permissions, on Opus while agy2 is usage-limited, never agy1", async () => {
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		const router = accountRouter(root);
		const anthropic = opusServer();
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: router.socketPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: process.env.FINIX_OMP_AGY_INTERACTIVE_DIRS,
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
		});
		delete process.env.OMP_BOT_NAME;
		delete process.env.PI_AGY_BOT;
		try {
			setMode("agy2-y0usaf", "ok");
			setMode("agy1-y0usaf", "ok");
			const own = await botSession(anthropic.port);
			expect((await own.turn("mine")).said).toContain("agy2-y0usaf answered");
			router.holds.set("antigravity-acp:agy2", { until: Date.now() + 15 * 60_000, disabled: false });
			expect((await own.turn("agy2 limited")).by).toBe("anthropic/claude-opus-5-5");
			router.holds.clear();
			expect((await own.turn("cleared")).said).toContain("agy2-y0usaf answered");
			const spawns = fakeLog().filter(entry => entry.ev === "spawn");
			expect(spawns.map(entry => entry.login)).toEqual(["agy2-y0usaf"]);
			for (const spawn of spawns) expect(spawn.argv).not.toContain("--dangerously-skip-permissions");
			expect(spawns[0].token).toBe(loginToken("agy2"));
			expect(router.replies.every(reply => reply.only === "antigravity-acp:agy2")).toBe(true);
			console.log("agy smoke: y0usaf's interactive session went agy2 -> Opus -> agy2 in agy2-y0usaf, never agy1, never with --dangerously-skip-permissions");
		} finally {
			router.stop();
			anthropic.stop(true);
		}
	}, 90000);

	it("hands off non-agy -> agy with budgeted history and session_history MCP read, delivers fallback deltas once, and resumes agy across OMP restarts", async () => {
		const root = path.join(process.env.HOME!, ".local/share/omp/antigravity-acp");
		const router = accountRouter(root);
		let opusTurn = 0;
		const anthropic = Bun.serve({
			port: 0,
			hostname: "127.0.0.1",
			fetch: () => {
				const n = ++opusTurn;
				const reply = n === 2 ? `opus-secret-middle-${"m".repeat(700)}` : `opus-reply-${n}`;
				return new Response(
					[
						{ type: "message_start", message: { id: `msg_h_${n}`, type: "message", role: "assistant", model: "claude-opus-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 } } },
						{ type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
						{ type: "content_block_delta", index: 0, delta: { type: "text_delta", text: reply } },
						{ type: "content_block_stop", index: 0 },
						{ type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 2 } },
						{ type: "message_stop" },
					]
						.map(event => `event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`)
						.join(""),
					{ headers: { "content-type": "text/event-stream" } },
				);
			},
		});
		const sessionDir = path.join(tempDir, "persisted-sessions");
		fs.mkdirSync(sessionDir, { recursive: true });
		fs.writeFileSync(path.join(tempDir, "models.yml"), `providers:\n  anthropic:\n    baseUrl: http://127.0.0.1:${anthropic.port}\n    apiKey: sk-ant-oat01-smoke\n`);
		fs.writeFileSync(path.join(process.env.HOME!, "fake-agy.recall"), "");
		fs.writeFileSync(path.join(process.env.HOME!, "fake-agy.history-tool"), JSON.stringify({ afterPosition: 0, limit: 10, maxCharsPerItem: 2000 }));
		Object.assign(process.env, {
			XDG_RUNTIME_DIR: path.join(tempDir, "run"),
			AUTH_ROUTER_SOCKET: router.socketPath,
			AGY_BIN: process.env.FINIX_OMP_AGY_GUARDED,
			PI_AGY_ACCOUNTS: ACCOUNTS,
			PI_AGY_DIRS: dirsOf("smoketest"),
			PI_AGY_BOT: "SmokeTest",
			OMP_BOT_NAME: "SmokeTest",
			PI_AGY_MCP_RELAY: process.env.FINIX_OMP_AGY_RELAY,
			OMP_AGY_HANDOFF_TOKEN_CAP: "1500",
		});
		const log = path.join(process.env.HOME!, "fake-agy.log");
		fs.rmSync(log, { force: true });
		const logEntries = () => (fs.existsSync(log) ? fs.readFileSync(log, "utf8").trim().split("\n").filter(Boolean).map(line => JSON.parse(line)) : []);
		const sentPrompts = () => logEntries().filter(entry => entry.ev === "line" && JSON.parse(entry.line).method === "session/prompt").map(entry => JSON.parse(entry.line).params);
		const sentMethod = (method: string) => logEntries().filter(entry => entry.ev === "line" && JSON.parse(entry.line).method === method).map(entry => JSON.parse(entry.line).params);

		const openSession = async (sessionManager: SessionManager, modelPattern: string) => {
			const authStorage = createInMemoryAuthStorage();
			authStorages.push(authStorage);
			const created = await createAgentSession({
				cwd: tempDir,
				agentDir: tempDir,
				authStorage,
				modelRegistry: new ModelRegistry(authStorage, path.join(tempDir, "models.yml")),
				settings: Settings.isolated({
					modelRoles: { default: modelPattern },
					retry: { fallbackChains: { default: ["anthropic/claude-opus-5-5"], "agy/gemini-4-neon": ["anthropic/claude-opus-5-5"] }, fallbackOn: "usage-limit" },
				}),
				sessionManager,
				disableExtensionDiscovery: true,
				additionalExtensionPaths: [process.env.FINIX_OMP_AGY_EXT!, process.env.FINIX_OMP_TOOLS_EXT!],
				modelPattern,
				contextFiles: [],
				promptTemplates: [],
				slashCommands: [],
				enableMCP: false,
				enableLsp: false,
				skipPythonPreflight: true,
				rules: [],
				preloadedCustomToolPaths: [],
				toolNames: ["read", "eval", "board_read"],
				hasUI: false,
			});
			sessions.push(created.session);
			expect(created.extensionsResult.errors).toEqual([]);
			await initializeExtensions(created.session, { reportSendError: () => {}, reportRuntimeError: () => {} });
			return created.session;
		};

		try {
			const sm1 = SessionManager.create(tempDir, sessionDir);
			const s1 = await openSession(sm1, "anthropic/claude-opus-5-5");
			await s1.sendUserMessage("first opus question about alpha");
			await s1.sendUserMessage(`middle opus question ${"q".repeat(700)}`);
			await s1.sendUserMessage("latest opus question about omega");
			const sessionFile = sm1.getSessionFile()!;
			expect(fs.existsSync(sessionFile)).toBe(true);

			const agyModel = s1.modelRegistry.find("agy", "gemini-4-neon")!;
			expect(agyModel).toBeDefined();
			await s1.setModel(agyModel);
			await s1.sendUserMessage("switch to neon now");

			const prompts1 = sentPrompts();
			expect(prompts1).toHaveLength(1);
			expect(prompts1[0].prompt[0].text).toContain("Provider context handoff (full_thread_summary)");
			expect(prompts1[0].prompt[0].text).toContain("first opus question about alpha");
			expect(prompts1[0].prompt[0].text).toContain("latest opus question about omega");
			expect(prompts1[0].prompt[0].text).toContain("session_history(");
			expect(prompts1[0].prompt[0].text).toMatch(/omitted [1-9]\d* items/);
			expect(prompts1[0].prompt[0].text.endsWith("\n\nUser message:\nswitch to neon now")).toBe(true);

			const fetched = logEntries().filter(entry => entry.ev === "history-tool");
			expect(fetched).toHaveLength(1);
			expect(fetched[0].tools).toContain("session_history");
			const parsedHistory = JSON.parse(fetched[0].result);
			expect(parsedHistory.entries.some((entry: { text: string }) => entry.text.includes("opus-secret-middle-"))).toBe(true);
			fs.rmSync(path.join(process.env.HOME!, "fake-agy.history-tool"), { force: true });

			await s1.sendUserMessage("follow up on neon");
			const prompts2 = sentPrompts();
			expect(prompts2).toHaveLength(2);
			expect(prompts2[1].prompt).toEqual([{ type: "text", text: "follow up on neon" }]);

			router.holds.set("antigravity-acp:agy2", { until: Date.now() + 15 * 60_000, disabled: false });
			await s1.sendUserMessage("missed fallback turn one");
			expect(s1.agent.state.messages.findLast(m => m.role === "assistant")).toMatchObject({ provider: "anthropic" });
			await s1.sendUserMessage("missed fallback turn two");
			expect(s1.agent.state.messages.findLast(m => m.role === "assistant")).toMatchObject({ provider: "anthropic" });
			router.holds.clear();

			await s1.sendUserMessage("back on neon after fallback");
			const prompts3 = sentPrompts();
			expect(prompts3).toHaveLength(3);
			expect(sentMethod("session/new")).toHaveLength(1);
			expect(prompts3[2].sessionId).toBe(prompts1[0].sessionId);
			expect(prompts3[2].prompt[0].text).toContain("Provider context handoff (delta_since_target_last_seen)");
			expect(prompts3[2].prompt[0].text).toContain("missed fallback turn one");
			expect(prompts3[2].prompt[0].text).toContain("missed fallback turn two");
			expect(prompts3[2].prompt[0].text).not.toContain("first opus question about alpha");
			expect(prompts3[2].prompt[0].text).not.toContain("follow up on neon");
			expect(prompts3[2].prompt[0].text.endsWith("\n\nUser message:\nback on neon after fallback")).toBe(true);

			await s1.sendUserMessage("steady state neon turn");
			expect(sentPrompts()[3].prompt).toEqual([{ type: "text", text: "steady state neon turn" }]);

			await s1.dispose();
			await Bun.sleep(200);

			const sm2 = await SessionManager.open(sessionFile, sessionDir);
			const s2 = await openSession(sm2, "agy/gemini-4-neon");
			await s2.sendUserMessage("resumed after full omp restart");
			const promptsAfterRestart = sentPrompts();
			expect(promptsAfterRestart).toHaveLength(5);
			expect(sentMethod("session/new")).toHaveLength(1);
			expect(sentMethod("session/load").map(params => params.sessionId)).toEqual([prompts1[0].sessionId]);
			expect(promptsAfterRestart[4].prompt).toEqual([{ type: "text", text: "resumed after full omp restart" }]);
			const restartAnswer = s2.agent.state.messages.findLast(m => m.role === "assistant");
			expect(JSON.stringify(restartAnswer)).toContain("steady state neon turn");
			expect(JSON.stringify(restartAnswer)).toContain("resumed after full omp restart");

			router.holds.set("antigravity-acp:agy2", { until: Date.now() + 15 * 60_000, disabled: false });
			await s2.sendUserMessage("pre-restart fallback turn");
			expect(s2.agent.state.messages.findLast(m => m.role === "assistant")).toMatchObject({ provider: "anthropic" });
			router.holds.clear();
			await s2.dispose();
			await Bun.sleep(200);

			const sm3 = await SessionManager.open(sessionFile, sessionDir);
			const s3 = await openSession(sm3, "agy/gemini-4-neon");
			await s3.sendUserMessage("after restart and fallback");
			const promptsAfterRestartDelta = sentPrompts();
			expect(promptsAfterRestartDelta).toHaveLength(6);
			expect(sentMethod("session/new")).toHaveLength(1);
			expect(sentMethod("session/load").map(params => params.sessionId)).toEqual([prompts1[0].sessionId, prompts1[0].sessionId]);
			expect(promptsAfterRestartDelta[5].prompt[0].text).toContain("Provider context handoff (delta_since_target_last_seen)");
			expect(promptsAfterRestartDelta[5].prompt[0].text).toContain("pre-restart fallback turn");
			expect(promptsAfterRestartDelta[5].prompt[0].text).not.toContain("steady state neon turn");
			expect(promptsAfterRestartDelta[5].prompt[0].text.endsWith("\n\nUser message:\nafter restart and fallback")).toBe(true);
			console.log("agy smoke: non-agy -> agy full handoff + session_history MCP read, agy -> Opus -> agy delta once, full OMP restart session/load, and restart-after-fallback session/load + delta all passed");
		} finally {
			delete process.env.OMP_AGY_HANDOFF_TOKEN_CAP;
			fs.rmSync(path.join(process.env.HOME!, "fake-agy.recall"), { force: true });
			fs.rmSync(path.join(process.env.HOME!, "fake-agy.history-tool"), { force: true });
			router.stop();
			anthropic.stop(true);
		}
	}, 90000);
});
