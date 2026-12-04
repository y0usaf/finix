import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

export default function agySystemExtension(pi: ExtensionAPI) {
	pi.on("before_agent_start", (event, ctx) => {
		if (ctx.model?.provider !== "antigravity-cli") return undefined;
		return { systemPrompt: event.systemPrompt.slice(1) };
	});
}
