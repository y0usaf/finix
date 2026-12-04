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

		for (const name of ["zoom", "secret", "ask"]) {
			const tool = session.getToolByName(name);
			expect(tool).toBeDefined();
			const wire = toolWireSchema(tool!);
			expect(wire.type).toBe("object");
		}
		console.log(`omp-extensions-smoke: loaded and initialized ${extensionsResult.extensions.length} extensions cleanly`);
	}, 30000);

});
