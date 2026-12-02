import { afterEach, beforeEach, describe, expect, it } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { ModelRegistry } from "@oh-my-pi/pi-coding-agent/config/model-registry";
import { Settings } from "@oh-my-pi/pi-coding-agent/config/settings";
import { initializeExtensions } from "@oh-my-pi/pi-coding-agent/modes/runtime-init";
import { createAgentSession } from "@oh-my-pi/pi-coding-agent/sdk";
import type { AgentSession } from "@oh-my-pi/pi-coding-agent/session/agent-session";
import type { AuthStorage } from "@oh-my-pi/pi-coding-agent/session/auth-storage";
import { SessionManager } from "@oh-my-pi/pi-coding-agent/session/session-manager";
import { Snowflake } from "@oh-my-pi/pi-utils";
import { createInMemoryAuthStorage } from "./helpers/agent-session-setup";
import pyCodemode from "./finix-py/extension";

const INTERPRETER = process.env.FINIX_PY_INTERPRETER;
if (!INTERPRETER) throw new Error("FINIX_PY_INTERPRETER unset");

type ToolResult = { content: Array<{ type: string; text?: string }>; isError?: boolean };
type Tool = { execute: (id: string, params: unknown, signal?: AbortSignal) => Promise<ToolResult> };

function text(result: ToolResult): string {
	return result.content.map(part => (part.type === "text" ? part.text ?? "" : "")).join("\n");
}

describe("finix py eval swap", () => {
	let tempDir: string;
	const authStorages: AuthStorage[] = [];
	const sessions: AgentSession[] = [];
	let py: Tool;
	let session: AgentSession;

	beforeEach(async () => {
		tempDir = path.join(os.tmpdir(), `finix-py-eval-${Snowflake.next()}`);
		fs.mkdirSync(tempDir, { recursive: true });
		const authStorage = createInMemoryAuthStorage();
		authStorages.push(authStorage);
		const created = await createAgentSession({
			cwd: tempDir,
			agentDir: tempDir,
			authStorage,
			modelRegistry: new ModelRegistry(authStorage, path.join(tempDir, "models.yml")),
			settings: Settings.isolated({
				"python.interpreter": INTERPRETER,
				"python.kernelMode": "session",
				"eval.js": false,
				"eval.autoBackground.enabled": false,
			}),
			sessionManager: SessionManager.inMemory(),
			disableExtensionDiscovery: true,
			extensions: [pyCodemode],
			skills: [],
			contextFiles: [],
			promptTemplates: [],
			slashCommands: [],
			enableMCP: false,
			enableLsp: false,
			skipPythonPreflight: true,
			rules: [],
			preloadedCustomToolPaths: [],
			toolNames: ["eval", "bash", "read"],
			hasUI: false,
		});
		session = created.session;
		sessions.push(session);
		await initializeExtensions(session, { reportSendError: () => {}, reportRuntimeError: () => {} });
		await session.setActiveToolsByName(["py"]);
		const tool = session.getToolByName("py");
		if (!tool) throw new Error("py tool not registered");
		py = tool as unknown as Tool;
	});

	afterEach(async () => {
		for (const s of sessions.splice(0)) await s.dispose();
		for (const a of authStorages.splice(0)) a.close();
		fs.rmSync(tempDir, { recursive: true, force: true });
	});

	it("a: subprocess stdout does not corrupt the cell protocol", async () => {
		const first = await py.execute("a1", {
			code: "import subprocess\nr = subprocess.run(['printf', 'JUNK'], capture_output=True, text=True)\nprint(r.stdout, r.returncode)",
		});
		expect(first.isError).not.toBe(true);
		expect(text(first)).toContain("JUNK");
		const second = await py.execute("a2", { code: "print(40 + 2)" });
		expect(second.isError).not.toBe(true);
		expect(text(second)).toContain("42");
	}, 120000);

	it("b: interrupt mid-cell preserves globals", async () => {
		const setup = await py.execute("b1", { code: "x = 42\nprint(x)" });
		expect(text(setup)).toContain("42");
		const controller = new AbortController();
		const timer = setTimeout(() => controller.abort(), 1000);
		let interrupted = false;
		let outcome = "";
		try {
			const aborted = await py.execute(
				"b2",
				{ code: "import time\ntime.sleep(10)\nprint('SHOULD_NOT_PRINT')", timeout_ms: 30000 },
				controller.signal,
			);
			outcome = `isError=${String(aborted.isError)} text=${text(aborted)}`;
			interrupted = aborted.isError === true;
		} catch (error) {
			outcome = `threw=${error instanceof Error ? error.message : String(error)}`;
			interrupted = true;
		} finally {
			clearTimeout(timer);
		}
		console.log(`interrupt outcome: ${outcome}`);
		expect(interrupted).toBe(true);
		expect(outcome).not.toContain("SHOULD_NOT_PRINT");
		const after = await py.execute("b3", { code: "print(x)" });
		expect(text(after)).toContain("42");
	}, 120000);

	it("c: await tool.bash works with only py active", async () => {
		const active = await session.getActiveToolNames();
		console.log(`active tools: ${active.join(",")}`);
		expect(active).toContain("py");
		expect(active).not.toContain("bash");
		console.log(`bash registered: ${session.getToolByName("bash") !== undefined}`);
		const result = await py.execute("c1", {
			code: "r = await tool.bash({'command': 'printf BRIDGE_OK'})\nprint(repr(r))",
			timeout_ms: 60000,
		});
		console.log(`bridge result isError=${String(result.isError)} text=${text(result)}`);
		expect(result.isError).not.toBe(true);
		expect(text(result)).toContain("BRIDGE_OK");
	}, 120000);

	it("d: imports numpy, pandas, PIL, fontTools from the configured interpreter", async () => {
		const result = await py.execute("d1", {
			code: "import numpy, pandas, PIL, fontTools\nprint(numpy.__version__, pandas.__version__, PIL.__version__, fontTools.version)",
		});
		expect(result.isError).not.toBe(true);
		expect(text(result)).toMatch(/\d+\.\d+/);
	}, 120000);
});
