import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";

const ALLOW: Record<string, true> = {
	eval: true,
	edit: true,
	read: true,
	ask: true,
	zoom: true,
	secret: true,
	yield: true,
	board_read: true,
	board_post: true,
	board_claim: true,
	board_release: true,
	web_search: true,
	web_fetch: true,
	web_crawl: true,
	agy_task: true,
};

const GOLDFISH_ALLOW: Record<string, true> = {
	read: true,
	grep: true,
	find: true,
	yield: true,
};

async function prune(pi: ExtensionAPI, ctx?: ExtensionContext): Promise<void> {
	const active = pi.getActiveTools();
	const allow = ctx?.agent?.name === "goldfish" ? GOLDFISH_ALLOW : ALLOW;
	if (allow === ALLOW && !active.includes("eval")) return;
	const kept = active.filter(name => name in allow);
	if (kept.length !== active.length) await pi.setActiveTools(kept);
}

export default function tools(pi: ExtensionAPI): void {
	pi.on("session_start", (_event, ctx) => prune(pi, ctx));
	pi.on("before_agent_start", (_event, ctx) => prune(pi, ctx));
}
