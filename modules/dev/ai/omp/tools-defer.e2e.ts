import { describe, expect, it } from "bun:test";
import type { AssistantMessage, Message } from "@oh-my-pi/pi-ai";
import { streamAnthropic } from "@oh-my-pi/pi-ai/providers/anthropic";
import { getBundledModel } from "@oh-my-pi/pi-catalog/models";

type WireTool = { name: string; defer_loading?: boolean };
type Payload = { tools?: WireTool[]; messages: { role: string; content: unknown }[] };

const TOOLS = ["read", "bash", "edit", "eval", "glob", "grep", "task", "wait", "write", "secret", "web_crawl", "web_fetch", "web_search", "zoom"];

async function hook(): Promise<(payload: unknown) => unknown> {
	const handlers = new Map<string, (event: { payload: unknown }) => unknown>();
	const pi = { on: (event: string, handler: (event: { payload: unknown }) => unknown) => handlers.set(event, handler), getServiceTiers: () => undefined, setServiceTier: () => {} };
	const mod = await import(process.env.FINIX_OMP_TOOLS_EXT!);
	mod.default(pi);
	const handler = handlers.get("before_provider_request")!;
	return payload => handler({ payload }) ?? payload;
}

async function wire(messages: Message[]): Promise<Payload> {
	const model = getBundledModel("anthropic", "claude-opus-5-5");
	const hideTools = await hook();
	let sent: Payload | undefined;
	const controller = new AbortController();
	controller.abort();
	await streamAnthropic(
		model as never,
		{ systemPrompt: ["system"], messages, tools: TOOLS.map(name => ({ name, description: `${name} tool`, parameters: { type: "object", properties: {} } })) },
		{
			apiKey: "sk-ant-oat01-check",
			isOAuth: true,
			signal: controller.signal,
			sessionId: "check",
			onPayload: payload => {
				sent = hideTools(payload) as Payload;
				return sent;
			},
		} as never,
	).result();
	if (!sent) throw new Error("no request body was built");
	return sent;
}

function assistant(text: string, timestamp: number, tools?: { declared: string[]; deferred: string[]; active: string[] }, messageIndex = 0): AssistantMessage {
	const message = {
		role: "assistant",
		content: [{ type: "text", text }],
		api: "anthropic-messages",
		provider: "anthropic",
		model: "claude-opus-5-5",
		usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } },
		stopReason: "stop",
		timestamp,
	} as AssistantMessage;
	if (tools) (message as unknown as { requestControls: unknown }).requestControls = { messageIndex, tools };
	return message;
}

const user = (text: string, timestamp: number): Message => ({ role: "user", content: [{ type: "text", text }], attribution: "user", timestamp });

function check(label: string, body: Payload): void {
	const tools = body.tools ?? [];
	const named = new Set(tools.map(tool => tool.name));
	const controls = body.messages.flatMap(message =>
		Array.isArray(message.content)
			? message.content.filter((block): block is { type: string; tool: { name: string } } => typeof block === "object" && block !== null && ["tool_addition", "tool_removal"].includes((block as { type: string }).type))
			: [],
	);
	console.log(`finix tools-defer: ${label}: tools ${JSON.stringify(tools.map(tool => [tool.name, tool.defer_loading === true]))}, controls ${JSON.stringify(controls.map(block => `${block.type}:${block.tool.name}`))}`);
	expect(tools.length).toBeGreaterThan(0);
	expect(tools.some(tool => tool.defer_loading !== true)).toBe(true);
	for (const block of controls) expect(named.has(block.tool.name)).toBe(true);
}

describe("finix tools.ts keeps a valid Anthropic request", () => {
	it("a fresh session sends eval undeferred", async () => {
		check("fresh session", await wire([user("hello", 1)]));
	});

	it("a session whose last Anthropic declaration predates eval (Wren, Dec 11) still sends an undeferred tool", async () => {
		const history: Message[] = [user("earlier", 1), assistant("ok", 2, { declared: ["bash"], deferred: [], active: ["bash"] }, 1), user("board mention", 3)];
		check("declaration from before eval", await wire(history));
	});

	it("a session that already declared eval keeps it undeferred", async () => {
		const history: Message[] = [user("earlier", 1), assistant("ok", 2, { declared: TOOLS, deferred: [], active: TOOLS }, 1), user("next", 3)];
		check("eval already declared", await wire(history));
	});
});
