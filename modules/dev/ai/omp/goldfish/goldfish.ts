import { randomBytes } from "node:crypto";
import {
	type AgentDefinition,
	type ExtensionAPI,
	type ExtensionContext,
	runSubprocess,
	settings,
} from "@oh-my-pi/pi-coding-agent";
import {
	buildAuditSnapshots,
	DEFAULT_PROMPT,
	formatGoldfishReport,
	type GoldfishAuditOptions,
	type GoldfishAuditResult,
	type GoldfishCheckOutput,
	type GoldfishFinding,
	type GoldfishKind,
	type GoldfishVerdict,
	normalizeResult,
	OUTPUT_SCHEMA,
	parseJsonPayload,
} from "./goldfish-core.ts";

export {
	formatGoldfishReport,
	type GoldfishAuditOptions,
	type GoldfishAuditResult,
	type GoldfishCheckOutput,
	type GoldfishFinding,
	type GoldfishKind,
	type GoldfishVerdict,
};

const TOOL_SCHEMA = {
	type: "object",
	additionalProperties: false,
	required: ["kind", "targets"],
	properties: {
		kind: { type: "string", enum: ["design", "code", "repo"] },
		targets: { type: "array", items: { type: "string" }, minItems: 1 },
		base_ref: { type: "string" },
		check: { type: "string" },
	},
};

function loadGoldfishAgent(): AgentDefinition {
	return {
		name: "goldfish",
		description: "Blind zero-history adversarial auditor",
		systemPrompt: DEFAULT_PROMPT,
		tools: ["read", "grep", "find"],
		model: ["@advisor"],
		thinkingLevel: "auto",
		structured: true,
		readSummarize: false,
		advisor: false,
		source: "user",
	};
}

export async function runGoldfishAudit(
	opts: GoldfishAuditOptions,
	ctx: ExtensionContext,
	signal?: AbortSignal,
): Promise<GoldfishAuditResult> {
	const snap = buildAuditSnapshots(opts, ctx.cwd);
	try {
		const agent = loadGoldfishAgent();
		const result = await runSubprocess({
			cwd: ctx.cwd,
			additionalDirectories: [snap.snapDir, ...snap.targetDirs],
			agent,
			task: snap.prompt,
			index: 0,
			id: `goldfish-${randomBytes(4).toString("hex")}`,
			structured: true,
			outputSchema: OUTPUT_SCHEMA,
			outputSchemaMode: "strict",
			outputSchemaSource: "caller",
			outputSchemaOverridesAgent: true,
			restrictToolNames: true,
			enableMCP: false,
			enableLsp: false,
			enableIrc: false,
			noContextFiles: true,
			sessionFile: null,
			persistArtifacts: false,
			modelRegistry: ctx.modelRegistry,
			settings: settings.overlay(
				{
					"grep.enabled": true,
					"glob.enabled": true,
					"find.enabled": "on",
				},
				{ derived: true },
			),
			signal,
		});

		const candidate =
			result.structuredOutput?.status === "valid"
				? result.structuredOutput.data
				: result.structuredOutput?.data ?? parseJsonPayload(result.output);
		const normalized = normalizeResult(candidate, result.resolvedModel ?? "", result.output);
		if (!normalized) {
			const detail =
				result.structuredOutput?.error || result.stderr || result.output.slice(0, 400) || "invalid structured output";
			throw new Error(`Goldfish audit failed (exit ${result.exitCode}): ${detail}`);
		}
		return normalized;
	} finally {
		snap.cleanup();
	}
}

export default function goldfish(pi: ExtensionAPI): void {
	pi.on("session_start", (_event, ctx) => {
		if (ctx.agent?.name === "goldfish") return;
		pi.registerTool({
			name: "goldfish",
			label: "Goldfish",
			description: "Run a blind, zero-history, read-only adversarial audit on specified targets.",
			parameters: TOOL_SCHEMA,
			async execute(_toolCallId, params, signal, _onUpdate, toolCtx) {
				const input = params as unknown as GoldfishAuditOptions;
				const result = await runGoldfishAudit(
					{
						kind: input.kind,
						targets: input.targets,
						base_ref: input.base_ref,
						check: input.check,
					},
					toolCtx,
					signal,
				);
				return {
					content: [{ type: "text", text: formatGoldfishReport(result) }],
					details: result,
				};
			},
		});
	});
}
