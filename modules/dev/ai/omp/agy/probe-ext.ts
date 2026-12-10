import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

const probe = globalThis as unknown as { agyProbe: { runs: number; hooked: unknown[] } };
probe.agyProbe = { runs: 0, hooked: [] };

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
}
