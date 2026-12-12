import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

const TOP_LEVEL: Record<string, true> = { eval: true, yield: true };

type Json = Record<string, unknown>;

const isJson = (value: unknown): value is Json => typeof value === "object" && value !== null && !Array.isArray(value);

function inner(entry: Json): Json {
	return isJson(entry.function) ? entry.function : isJson(entry.toolSpec) ? entry.toolSpec : entry;
}

function toolName(entry: unknown): string | undefined {
	if (!isJson(entry)) return undefined;
	const name = inner(entry).name;
	return typeof name === "string" ? name.replace(/^_/, "") : undefined;
}

function declarations(tools: unknown[]): Json[] {
	return tools.flatMap(entry =>
		isJson(entry) && Array.isArray(entry.functionDeclarations) ? entry.functionDeclarations.filter(isJson) : isJson(entry) ? [entry] : [],
	);
}

function signature(schema: unknown, depth = 0): string {
	if (!isJson(schema) || !isJson(schema.properties) || depth > 1) return "";
	const required = Array.isArray(schema.required) ? schema.required : [];
	return Object.entries(schema.properties)
		.map(([key, value]) => {
			const items = isJson(value) && value.type === "array" ? value.items : value;
			const inside = signature(items, depth + 1);
			const shape = inside ? (items === value ? `{${inside}}` : `[{${inside}}]`) : "";
			return `${key}${required.includes(key) ? "" : "?"}${shape}`;
		})
		.join(", ");
}

function catalog(hidden: Json[]): string {
	const lines = hidden.map(entry => {
		const spec = inner(entry);
		const schema = spec.input_schema ?? spec.parameters ?? spec.parametersJsonSchema ?? (isJson(spec.inputSchema) ? spec.inputSchema.json : undefined);
		const description = typeof spec.description === "string" ? spec.description.trim() : "";
		return `### ${toolName(entry)}(${signature(schema)})\n${description}`;
	});
	return `\n\n## Nested tools\nCall these only as \`await tool.<name>({...})\` inside eval; \`?\` marks an optional field.\n\n${lines.join("\n\n")}`;
}

function describe(entry: unknown, extra: string): unknown {
	if (!isJson(entry)) return entry;
	const spec = inner(entry);
	const described = { ...spec, description: `${typeof spec.description === "string" ? spec.description : ""}${extra}` };
	if (isJson(entry.function)) return { ...entry, function: described };
	if (isJson(entry.toolSpec)) return { ...entry, toolSpec: described };
	return described;
}

function narrow(tools: unknown[], keepName: (name: string) => boolean): unknown[] {
	const keep = (entry: unknown): boolean => {
		const name = toolName(entry);
		return name === undefined || keepName(name);
	};
	const extra = catalog(declarations(tools).filter(entry => !keep(entry)));
	const mark = (entry: unknown): unknown => (toolName(entry) === "eval" ? describe(entry, extra) : entry);
	const kept = tools.flatMap(entry => {
		if (isJson(entry) && Array.isArray(entry.functionDeclarations)) {
			const shown = entry.functionDeclarations.filter(keep).map(mark);
			return shown.length > 0 ? [{ ...entry, functionDeclarations: shown }] : [];
		}
		return keep(entry) ? [mark(entry)] : [];
	});
	const cached = tools.at(-1);
	const last = kept.at(-1);
	if (isJson(cached) && cached.cache_control && isJson(last) && !last.cache_control) kept[kept.length - 1] = { ...last, cache_control: cached.cache_control };
	return kept;
}

function unreference(messages: unknown, keep: (name: string) => boolean): unknown {
	if (!Array.isArray(messages)) return messages;
	return messages.flatMap(message => {
		if (!isJson(message) || !Array.isArray(message.content)) return [message];
		const content = message.content.filter(
			block => !isJson(block) || (block.type !== "tool_addition" && block.type !== "tool_removal") || keep(toolName(block.tool) ?? ""),
		);
		if (content.length === message.content.length) return [message];
		return content.length > 0 ? [{ ...message, content }] : [];
	});
}

function hideTools(payload: unknown): unknown {
	if (!isJson(payload)) return undefined;
	const choice = toolName(payload.tool_choice);
	const keep = (name: string): boolean => name in TOP_LEVEL || name === choice;
	const visit = (container: unknown): Json | undefined => {
		if (!isJson(container) || !Array.isArray(container.tools) || !declarations(container.tools).some(entry => toolName(entry) === "eval")) return undefined;
		return { ...container, tools: narrow(container.tools, keep) };
	};
	const top = visit(payload);
	if (top) {
		const shown = Array.isArray(top.tools) ? top.tools : [];
		const allDeferred = shown.length > 0 && shown.every(entry => isJson(entry) && entry.defer_loading === true);
		const tools = allDeferred ? shown.map(entry => (isJson(entry) ? Object.fromEntries(Object.entries(entry).filter(([key]) => key !== "defer_loading")) : entry)) : shown;
		const named = new Set(shown.map(toolName).filter((name): name is string => name !== undefined));
		const visible = allDeferred ? (name: string) => keep(name) && !named.has(name) : keep;
		return Array.isArray(top.messages) ? { ...top, tools, messages: unreference(top.messages, visible) } : { ...top, tools };
	}
	for (const key of ["config", "toolConfig"]) {
		const nested = visit(payload[key]);
		if (nested) return { ...payload, [key]: nested };
	}
	return undefined;
}

const FAST_TIERS: Record<string, true> = { priority: true, ultrafast: true };

function disableFastMode(pi: ExtensionAPI): void {
	const tiers = pi.getServiceTiers?.();
	if (!tiers) return;
	for (const [family, tier] of Object.entries(tiers)) {
		if (typeof tier === "string" && tier in FAST_TIERS) {
			pi.setServiceTier(family as Parameters<ExtensionAPI["setServiceTier"]>[0], undefined);
		}
	}
}


export default function tools(pi: ExtensionAPI): void {
	pi.on("session_start", () => disableFastMode(pi));
	pi.on("session_switch", () => disableFastMode(pi));
	pi.on("before_agent_start", () => disableFastMode(pi));
	pi.on("before_provider_request", (event, ctx) => (ctx?.model?.provider === "agy" ? undefined : hideTools(event.payload)));
}
