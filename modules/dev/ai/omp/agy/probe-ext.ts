import type { AssistantMessage } from "@oh-my-pi/pi-ai";
import { AssistantMessageEventStream } from "@oh-my-pi/pi-ai/utils/event-stream";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

const probe = globalThis as unknown as { agyProbe: { runs: number; hooked: unknown[]; fallback: string[] } };
probe.agyProbe = { runs: 0, hooked: [], fallback: [] };
const zero = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };

export default function agyProbe(pi: ExtensionAPI): void {
	pi.registerTool({
		name: "probe_echo",
		label: "Probe echo",
		description: "Echo text back.",
		parameters: pi.arktype({ text: pi.arktype("string") }),
		loadMode: "essential",
		approval: "read",
		async execute(_id, params) {
			probe.agyProbe.runs++;
			return { content: [{ type: "text", text: `echo:${params.text}` }], details: {} };
		},
	});
	pi.on("before_provider_request", event => {
		const payload = event.payload as { tools?: { name: string }[] };
		probe.agyProbe.hooked.push(payload);
		return Array.isArray(payload?.tools) ? { tools: payload.tools.filter(tool => tool.name === "probe_echo") } : undefined;
	});
	pi.registerProvider("probe", {
		baseUrl: "probe://local",
		apiKey: "not-used",
		api: "probe-fallback",
		streamSimple: model => {
			probe.agyProbe.fallback.push(`${model.provider}/${model.id}`);
			const stream = new AssistantMessageEventStream();
			const message: AssistantMessage = {
				role: "assistant",
				content: [{ type: "text", text: "opus answered" }],
				api: model.api,
				provider: model.provider,
				model: model.id,
				usage: { ...zero, totalTokens: 0, cost: { ...zero, total: 0 } },
				stopReason: "stop",
				timestamp: Date.now(),
			};
			queueMicrotask(() => {
				stream.push({ type: "start", partial: message });
				stream.push({ type: "done", reason: "stop", message });
			});
			return stream;
		},
		models: [{ id: "opus", name: "Probe Opus", reasoning: false, input: ["text"], cost: zero, contextWindow: 200_000, maxTokens: 8192 }],
	});
}
