import { spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { existsSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import {
	buildAuditSnapshots,
	DEFAULT_PROMPT,
	type GoldfishKind,
	normalizeResult,
	parseJsonPayload,
} from "./goldfish-core.ts";

const FALLBACK_ADVISOR = "antigravity-cli/gemini-4-neon";
const USAGE =
	"usage: goldfish-audit --kind design|code|repo --target PATH [--target PATH ...] [--base REF] [--check-file PATH] [--cwd DIR]";

const CONFIG_OVERLAY = {
	advisor: { enabled: false },
	tools: { xdev: false },
	mcp: { enableProjectConfig: false },
	grep: { enabled: true },
	glob: { enabled: true },
	find: { enabled: "on" },
};

interface CliArgs {
	kind: GoldfishKind;
	targets: string[];
	base?: string;
	checkFile?: string;
	cwd: string;
}

function fail(message: string, code = 1): never {
	process.stderr.write(`goldfish-audit: ${message}\n`);
	process.exit(code);
}

function parseArgs(argv: string[]): CliArgs {
	let kind: string | undefined;
	const targets: string[] = [];
	let base: string | undefined;
	let checkFile: string | undefined;
	let cwd = process.cwd();

	const takeValue = (idx: number, flag: string, inline?: string): [string, number] => {
		if (inline !== undefined) return [inline, idx];
		const next = argv[idx + 1];
		if (next === undefined) fail(`${flag} requires a value`, 2);
		return [next, idx + 1];
	};

	for (let i = 0; i < argv.length; i += 1) {
		const raw = argv[i];
		if (raw === "-h" || raw === "--help") {
			process.stdout.write(`${USAGE}\n`);
			process.exit(0);
		}
		const eq = raw.indexOf("=");
		const flag = eq >= 0 ? raw.slice(0, eq) : raw;
		const inline = eq >= 0 ? raw.slice(eq + 1) : undefined;
		switch (flag) {
			case "--kind": {
				const [val, nextIdx] = takeValue(i, flag, inline);
				kind = val;
				i = nextIdx;
				break;
			}
			case "--target": {
				const [val, nextIdx] = takeValue(i, flag, inline);
				targets.push(val);
				i = nextIdx;
				break;
			}
			case "--base": {
				const [val, nextIdx] = takeValue(i, flag, inline);
				base = val;
				i = nextIdx;
				break;
			}
			case "--check-file": {
				const [val, nextIdx] = takeValue(i, flag, inline);
				checkFile = val;
				i = nextIdx;
				break;
			}
			case "--cwd": {
				const [val, nextIdx] = takeValue(i, flag, inline);
				cwd = resolve(val);
				i = nextIdx;
				break;
			}
			default:
				fail(`unknown argument: ${raw}`, 2);
		}
	}

	if (kind !== "design" && kind !== "code" && kind !== "repo") {
		fail("--kind must be one of: design, code, repo", 2);
	}
	if (targets.length === 0) {
		fail("at least one --target is required", 2);
	}
	if (!existsSync(cwd) || !statSync(cwd).isDirectory()) {
		fail(`cwd is not a directory: ${cwd}`, 2);
	}
	return { kind, targets, base, checkFile, cwd };
}

function resolveAdvisorModel(): string {
	const cfgPath = join(homedir(), ".omp", "agent", "config.yml");
	if (!existsSync(cfgPath)) return FALLBACK_ADVISOR;
	try {
		const raw = readFileSync(cfgPath, "utf8");
		const parsed = (typeof Bun !== "undefined" && Bun.YAML?.parse ? Bun.YAML.parse(raw) : JSON.parse(raw)) as Record<
			string,
			unknown
		> | null;
		const roles = parsed && typeof parsed === "object" ? (parsed.modelRoles as Record<string, unknown> | undefined) : undefined;
		const advisor = roles && typeof roles === "object" ? roles.advisor : undefined;
		if (typeof advisor === "string" && advisor.trim()) return advisor.trim();
	} catch {}
	return FALLBACK_ADVISOR;
}

function runOmp(bin: string, args: string[], cwd: string): Promise<{ code: number | null; signal: NodeJS.Signals | null; stdout: string; stderr: string }> {
	return new Promise((resolvePromise, reject) => {
		const env: Record<string, string | undefined> = { ...process.env };
		delete env.OMP_BOT_NAME;
		delete env.OMP_BOT_MEMORY;
		for (const key of Object.keys(env)) {
			if (key.startsWith("OPTCHAT_")) delete env[key];
		}

		const child = spawn(bin, args, {
			cwd,
			env,
			stdio: ["ignore", "pipe", "pipe"],
		});

		const forward = (sig: NodeJS.Signals) => {
			if (child.exitCode === null && child.signalCode === null) child.kill(sig);
		};
		const onSigterm = () => forward("SIGTERM");
		const onSigint = () => forward("SIGINT");
		process.on("SIGTERM", onSigterm);
		process.on("SIGINT", onSigint);

		const cleanupSignals = () => {
			process.off("SIGTERM", onSigterm);
			process.off("SIGINT", onSigint);
		};

		let stdout = "";
		let stderr = "";
		child.stdout.setEncoding("utf8");
		child.stderr.setEncoding("utf8");
		child.stdout.on("data", chunk => {
			stdout += chunk;
		});
		child.stderr.on("data", chunk => {
			stderr += chunk;
		});
		child.on("error", err => {
			cleanupSignals();
			reject(err);
		});
		child.on("close", (code, signal) => {
			cleanupSignals();
			resolvePromise({ code, signal, stdout, stderr });
		});
	});
}

async function main(): Promise<void> {
	const cli = parseArgs(process.argv.slice(2));
	const snap = buildAuditSnapshots(
		{
			kind: cli.kind,
			targets: cli.targets,
			base_ref: cli.base,
			check_file: cli.checkFile,
		},
		cli.cwd,
	);
	const tmpCfg = join(dirname(snap.snapDir), `goldfish-cfg-${randomBytes(6).toString("hex")}.yml`);
	try {
		writeFileSync(tmpCfg, `${JSON.stringify(CONFIG_OVERLAY)}\n`, { encoding: "utf8", mode: 0o600 });
		const advisor = resolveAdvisorModel();
		const extDir = join(homedir(), ".omp", "agent", "ext");
		const authExts = ["crest-auth.ts", "crest-reroute.ts"]
			.map(name => join(extDir, name))
			.filter(p => existsSync(p));
		const bin = process.env.OMP_HELPER_BIN || "omp";
		const args: string[] = [
			"--no-session",
			"--no-context-files",
			"--no-extensions",
			...authExts.flatMap(p => ["-e", p]),
			"--no-skills",
			"--no-rules",
			"--no-lsp",
			"--tools=read,grep,find",
			"--model",
			advisor,
			"--thinking=auto",
			"--config",
			tmpCfg,
			"--add-dir",
			snap.snapDir,
			...snap.targetDirs.flatMap(dir => ["--add-dir", dir]),
			"--system-prompt",
			DEFAULT_PROMPT,
			"-p",
			snap.prompt,
		];

		const res = await runOmp(bin, args, cli.cwd);
		if (res.code !== 0) {
			const detail = res.stderr.trim() || res.stdout.trim().slice(0, 400) || `signal ${res.signal ?? "unknown"}`;
			throw new Error(`omp exited ${res.code ?? "null"}: ${detail}`);
		}
		const normalized = normalizeResult(parseJsonPayload(res.stdout), advisor, res.stdout);
		if (!normalized) {
			const detail = res.stderr.trim() || res.stdout.trim().slice(0, 400) || "empty output";
			throw new Error(`malformed audit output: ${detail}`);
		}
		process.stdout.write(
			`${JSON.stringify({
				verdict: normalized.verdict,
				summary: normalized.summary,
				findings: normalized.findings,
				model: normalized.model,
			})}\n`,
		);
	} finally {
		snap.cleanup();
		rmSync(tmpCfg, { force: true });
	}
}

main().catch(err => {
	fail(err instanceof Error ? err.message : String(err), 1);
});
