import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

const ALLOW: Record<string, true> = {
	bash: true,
};

const GOLDFISH_ALLOW: Record<string, true> = {
	read: true,
	grep: true,
	find: true,
	yield: true,
};

async function prune(pi: ExtensionAPI, ctx?: ExtensionContext): Promise<void> {
	const allow = ctx?.agent?.name === "goldfish" ? GOLDFISH_ALLOW : ALLOW;
	const active = pi.getActiveTools();
	const kept = active.filter(name => name in allow);
	if (kept.length !== active.length) await pi.setActiveTools(kept);
}

export default function tools(pi: ExtensionAPI): void {
	pi.on("session_start", (_event, ctx) => prune(pi, ctx));
	pi.on("before_agent_start", (_event, ctx) => prune(pi, ctx));
}
