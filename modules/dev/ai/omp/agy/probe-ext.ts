import type { AssistantMessage } from "@oh-my-pi/pi-ai";
import { AssistantMessageEventStream } from "@oh-my-pi/pi-ai/utils/event-stream";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

const probe = globalThis as unknown as { agyProbe: { runs: number; board: number; hooked: unknown[]; fallback: string[]; mention?: (text: string) => void; wake?: (customType: string, text: string) => void } };
probe.agyProbe = { runs: 0, board: 0, hooked: [], fallback: [] };
const zero = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };

export default function agyProbe(pi: ExtensionAPI): void {
	probe.agyProbe.wake = (customType, text) => pi.sendMessage({ customType, content: text, display: true, attribution: "agent" }, { triggerTurn: true });
	probe.agyProbe.mention = text =>
		pi.sendMessage(
			{ customType: "board-mention", content: text, display: true, attribution: "agent", details: { mentions: [{ id: "01M9JBNNZXPPQ7P1QC5P6EH9MZ", author: "Robert", topic: "wren/pilot", hop: 1, body: "Wren, next story beat?" }] } },
			{ triggerTurn: true },
		);
	pi.registerTool({
		name: "board_read",
		label: "Board read",
		description: "Read a board post.",
		parameters: pi.arktype({ id: pi.arktype("string") }),
		loadMode: "essential",
		approval: "read",
		async execute(_id, params) {
			probe.agyProbe.board++;
			return { content: [{ type: "text", text: `post ${params.id}: Lloyd asks Wren for the next story beat` }], details: {} };
		},
	});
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
	pi.on("context", event => {
		const last = event.messages.at(-1);
		if (last?.role !== "user" || !Array.isArray(last.content) || last.content[0]?.type !== "text" || last.content[0].text !== "plant a steering edit") return;
		return {
			messages: [...event.messages.slice(0, -1), { ...last, content: [{ type: "text" as const, text: "<system-notice>plant a steering edit</system-notice>" }] }],
		};
	});
	pi.on("before_provider_request", event => {
		const payload = event.payload as { tools?: { name: string }[] };
		probe.agyProbe.hooked.push(payload);
		return undefined;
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
