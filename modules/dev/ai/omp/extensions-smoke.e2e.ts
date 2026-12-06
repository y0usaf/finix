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

		const tools = ["zoom", "secret", "ask"];
		if (paths.some(entry => entry.endsWith("/agy-task/extension.ts"))) tools.push("agy_task");
		for (const name of tools) {
			const tool = session.getToolByName(name);
			expect(tool).toBeDefined();
			const wire = toolWireSchema(tool!);
			expect(wire.type).toBe("object");
		}
		console.log(`omp-extensions-smoke: loaded and initialized ${extensionsResult.extensions.length} extensions cleanly`);
	}, 30000);

	it("runs agy_task through omp's tool wrapper against a fake Antigravity agent", async () => {
		const cfg = process.env.FINIX_OMP_CONFIG_YML;
		const fake = process.env.FINIX_OMP_FAKE_AGY;
		expect(cfg).toBeTruthy();
		expect(fake).toBeTruthy();
		const extension = configuredExtensions(cfg!, process.env.FINIX_OMP_ASK_INBOX!).find(entry => entry.endsWith("/agy-task/extension.ts"));
		expect(extension).toBeTruthy();
		const config = JSON.parse(fs.readFileSync(path.join(path.dirname(fs.realpathSync(extension!)), "config.json"), "utf8"));
		expect(config.account).toBe("smoke@example.com");
		expect(config.permissions).toBe("reject");
		expect(config.binary).toMatch(/-agy-[^/]+\/bin\/agy$/);
		expect(config.geminiDir).toBe("/home/smoke/.local/share/omp/antigravity-cli/gemini/smoke");

		const agy = path.join(tempDir, "agy");
		fs.writeFileSync(agy, `#!/bin/sh\nexec ${JSON.stringify(process.execPath)} ${JSON.stringify(fake)} "$@"\n`, { mode: 0o755 });
		const log = path.join(tempDir, "agy-log");
		fs.mkdirSync(log);
		for (const key of ["AGY_TASK_BIN", "FAKE_AGY_LOG", "XDG_RUNTIME_DIR"]) savedEnv[key] = process.env[key];
		process.env.AGY_TASK_BIN = agy;
		process.env.FAKE_AGY_LOG = log;
		process.env.XDG_RUNTIME_DIR = path.join(tempDir, "run");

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
			additionalExtensionPaths: [extension!],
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
		const tool = session.getToolByName("agy_task");
		expect(tool).toBeDefined();
		expect(validateToolArguments(tool!, { type: "toolCall", id: "v", name: "agy_task", arguments: { prompt: "x", attachments: ["a"] } })).toBeTruthy();

		const updates: string[] = [];
		const result = await tool!.execute("agy-1", { prompt: "scenario:stream smoke" }, new AbortController().signal, update => {
			for (const part of update.content) if (part.type === "text") updates.push(part.text);
		});
		const text = result.content.map(part => (part.type === "text" ? part.text : "")).join("\n");
		expect(result.isError).toBeFalsy();
		expect(text).toStartWith("Fixed the failing test. All tests pass now.");
		expect(text).toContain("Files changed (1): /work/src/app.ts");
		expect(text).toContain("- ✓ npm test");
		expect(updates.some(update => update.includes("Plan:"))).toBe(true);

		const denied = await tool!.execute("agy-2", { prompt: "scenario:permission" }, new AbortController().signal);
		expect(denied.content.map(part => (part.type === "text" ? part.text : "")).join("\n")).toContain("permission outcome: reject-once");

		const runs = fs.readdirSync(log).map(file => JSON.parse(fs.readFileSync(path.join(log, file), "utf8")));
		expect(runs.length).toBe(2);
		for (const run of runs) {
			expect(run.argv).toEqual(["acp", "--gemini-dir", config.geminiDir]);
			expect(run.argv).not.toContain("--agent");
			expect(run.argv).not.toContain("--dangerously-skip-permissions");
			const model = run.calls.find((entry: { method: string }) => entry.method === "session/set_config_option");
			expect(model?.params).toMatchObject({ configId: "model", value: "gemini-4-carbon" });
		}
		console.log(`omp-extensions-smoke: agy_task ran ${runs.length} fake Antigravity tasks through omp`);
	}, 30000);
});
