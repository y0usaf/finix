import { afterEach, beforeEach, describe, expect, it } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { toolWireSchema, validateToolArguments } from "@oh-my-pi/pi-ai";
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
		expect(paths.length).toBeGreaterThanOrEqual(15);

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

		for (const name of ["memory_search", "memory_read", "secret", "message_helper", "goldfish", "ask", "py"]) {
			const tool = session.getToolByName(name);
			expect(tool).toBeDefined();
			const wire = toolWireSchema(tool!);
			expect(wire.type).toBe("object");
		}
		console.log(`omp-extensions-smoke: loaded and initialized ${extensionsResult.extensions.length} extensions cleanly`);
	}, 30000);

	it("validates schemas and executes memory_search and memory_read end-to-end", async () => {
		const cfg = process.env.FINIX_OMP_CONFIG_YML;
		const askInbox = process.env.FINIX_OMP_ASK_INBOX;
		const optchatPath = configuredExtensions(cfg!, askInbox!).find(p => p.endsWith("/optchat/extension.ts"));
		expect(optchatPath).toBeTruthy();

		const optchatDir = path.join(tempDir, "optchat-e2e");
		fs.mkdirSync(path.join(optchatDir, "log"), { recursive: true });
		fs.mkdirSync(path.join(optchatDir, "spills"), { recursive: true });
		const seededTs = 1_796_200_000_000;
		const seededRow = {
			v: 2,
			ts: seededTs,
			role: "user",
			session: "smoke-sess-1",
			name: "SmokeTest",
			text: "remember quartz-lantern-1941 deployment check",
		};
		fs.writeFileSync(path.join(optchatDir, "log", "smoke-sess-1.jsonl"), `${JSON.stringify(seededRow)}\n`);
		fs.writeFileSync(path.join(optchatDir, "spills", "spill-smoke-1.txt"), "spilled-payload-alpha-1941\nsecond-line\n");

		process.env.OPTCHAT_DIR = optchatDir;
		process.env.OPTCHAT_CACHE_DIR = path.join(tempDir, "optchat-cache-e2e");
		delete process.env.OPTCHAT_BOT;
		delete process.env.OPTCHAT_BOTS;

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
			additionalExtensionPaths: [optchatPath!],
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

		const searchTool = session.getToolByName("memory_search");
		const readTool = session.getToolByName("memory_read");
		expect(searchTool).toBeDefined();
		expect(readTool).toBeDefined();

		const searchWire = toolWireSchema(searchTool!);
		expect(searchWire.type).toBe("object");
		expect(searchWire.required).toContain("query");
		expect((searchWire.properties as Record<string, unknown>).query).toBeDefined();

		const readWire = toolWireSchema(readTool!);
		expect(readWire.type).toBe("object");
		expect((readWire.properties as Record<string, unknown>).eventId).toBeDefined();
		expect((readWire.properties as Record<string, unknown>).spillId).toBeDefined();

		const validSearchArgs = validateToolArguments(searchTool!, {
			type: "toolCall",
			id: "tc-search-1",
			name: "memory_search",
			arguments: { query: "quartz-lantern-1941", mode: "fts", since: 0, limit: 5 },
		});
		expect(validSearchArgs).toEqual({ query: "quartz-lantern-1941", mode: "fts", since: 0, limit: 5 });

		const validSearchStringSince = validateToolArguments(searchTool!, {
			type: "toolCall",
			id: "tc-search-2",
			name: "memory_search",
			arguments: { query: "quartz-lantern-1941", since: "2026-01-01" },
		});
		expect(validSearchStringSince).toEqual({ query: "quartz-lantern-1941", since: "2026-01-01" });

		expect(() =>
			validateToolArguments(searchTool!, {
				type: "toolCall",
				id: "tc-search-bad",
				name: "memory_search",
				arguments: { query: "quartz-lantern-1941", mode: "invalid-mode" },
			}),
		).toThrow();

		const searchRes = await searchTool!.execute("tc-search-1", validSearchArgs, undefined, undefined);
		const searchText = searchRes.content.map(c => (c.type === "text" ? c.text : "")).join("\n");
		expect(searchText).toContain("quartz-lantern-1941");
		const idMatch = /\[#(\d+)\]/.exec(searchText);
		expect(idMatch).toBeTruthy();
		const eventId = Number(idMatch![1]);

		const validReadEventArgs = validateToolArguments(readTool!, {
			type: "toolCall",
			id: "tc-read-ev",
			name: "memory_read",
			arguments: { eventId },
		});
		const readEventRes = await readTool!.execute("tc-read-ev", validReadEventArgs, undefined, undefined);
		const readEventText = readEventRes.content.map(c => (c.type === "text" ? c.text : "")).join("\n");
		expect(readEventText).toContain("remember quartz-lantern-1941 deployment check");

		const validReadSpillArgs = validateToolArguments(readTool!, {
			type: "toolCall",
			id: "tc-read-spill",
			name: "memory_read",
			arguments: { spillId: "spill-smoke-1", offset: 0, limit: 64 },
		});
		const readSpillRes = await readTool!.execute("tc-read-spill", validReadSpillArgs, undefined, undefined);
		const readSpillText = readSpillRes.content.map(c => (c.type === "text" ? c.text : "")).join("\n");
		expect(readSpillText).toContain("spilled-payload-alpha-1941");

		console.log(`omp-extensions-smoke: memory_search hit -> ${searchText.trim()}`);
		console.log(`omp-extensions-smoke: memory_read event -> ${readEventText.trim()}`);
		console.log(`omp-extensions-smoke: memory_read spill -> ${readSpillText.trim()}`);
	}, 30000);
});
