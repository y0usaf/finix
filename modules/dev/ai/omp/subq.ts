import type { ExtensionAPI, ProviderModelConfig } from "@oh-my-pi/pi-coding-agent";

const BASE_URL = "https://api.subq.ai/v1";
const TOKEN_FILE = "/home/y0usaf/Tokens/SUBQ_API_KEY.txt";
const API_KEY =
	'!if [ -n "${SUBQ_API_KEY:-}" ]; then printf %s "$SUBQ_API_KEY"; ' +
	`elif [ -r ${TOKEN_FILE} ]; then cat ${TOKEN_FILE}; ` +
	`else printf 'subq: SUBQ_API_KEY unset and ${TOKEN_FILE} unreadable\\n' >&2; exit 1; fi`;

type Thinking = NonNullable<ProviderModelConfig["thinking"]>;
type EffortLevel = Thinking["efforts"][number];

const SAVANT = {
	input: ["text", "image"],
	cost: { input: 0.1, output: 0.5, cacheRead: 0.01, cacheWrite: 0 },
	contextWindow: 4194304,
	maxTokens: 128000,
	reasoning: true,
} as const;

function thinking(): Thinking {
	return {
		mode: "effort",
		efforts: ["low" as EffortLevel, "high" as EffortLevel, "max" as EffortLevel],
		defaultLevel: "high" as EffortLevel,
		requiresEffort: true,
	};
}

function entry(id: string, name: string): ProviderModelConfig {
	return {
		id,
		name,
		input: [...SAVANT.input],
		cost: { ...SAVANT.cost },
		contextWindow: SAVANT.contextWindow,
		maxTokens: SAVANT.maxTokens,
		reasoning: SAVANT.reasoning,
		thinking: thinking(),
	};
}

async function catalog(apiKey: string | undefined): Promise<readonly ProviderModelConfig[]> {
	const headers: Record<string, string> = { accept: "application/json" };
	if (apiKey !== undefined) headers.authorization = `Bearer ${apiKey}`;
	try {
		const response = await globalThis.fetch(`${BASE_URL}/models`, { headers });
		if (!response.ok) {
			await response.body?.cancel();
			return [];
		}
		const payload: unknown = await response.json();
		if (typeof payload !== "object" || payload === null || !("data" in payload) || !Array.isArray(payload.data)) {
			return [];
		}
		const rows: unknown[] = payload.data;
		const models: ProviderModelConfig[] = [];
		for (const row of rows) {
			if (typeof row !== "object" || row === null || !("id" in row) || typeof row.id !== "string") continue;
			if (row.id.toLowerCase().includes("snap")) continue;
			const label = "name" in row && typeof row.name === "string" && row.name.trim().length > 0 ? row.name : row.id;
			models.push(entry(row.id, label));
		}
		return models;
	} catch {
		return [];
	}
}

export default function subq(pi: ExtensionAPI): void | Promise<void> {
	pi.registerProvider("subq", {
		baseUrl: BASE_URL,
		apiKey: API_KEY,
		api: "openai-completions",
		models: [entry("subq-savant-1.4", "SubQ Savant 1.4")],
		fetchDynamicModels: catalog,
	});
}
