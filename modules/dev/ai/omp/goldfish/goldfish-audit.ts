import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";

const USAGE =
	"usage: goldfish-audit --kind design|code|repo --target PATH [--target PATH ...] [--base REF] [--check-file PATH] [--cwd DIR]";
const FALLBACK_ADVISOR = "anthropic/claude-opus-5-5";
const MAX_DIFF = 200_000;
const MAX_CHECK = 40_000;
const KINDS = ["design", "code", "repo"];
const VERDICTS = ["SHIP", "FIX_FIRST", "RETHINK"];
const OVERLAY = {
	advisor: { enabled: false },
	tools: { xdev: false },
	mcp: { enableProjectConfig: false },
	grep: { enabled: true },
	glob: { enabled: true },
	find: { enabled: "on" },
};
const PROMPT = [
	"You are Goldfish, a blind, zero-history adversarial auditor. You have no conversation history and no allegiance to the author.",
	"",
	"Rules:",
	"- Inspect only the provided target paths and snapshot files using `read`, `grep`, and `find`.",
	"- Default verdict is `SHIP`. Returning `SHIP` with zero blocking findings when the artifact is sound is a successful audit. Never invent defects to justify running.",
	"- Use `FIX_FIRST` only when there is at least one concrete `blocking` finding with an exact `file:line`, a reproducible failure scenario (logic bug, race condition, security flaw, resource leak, broken contract, or wrong runtime behavior), and a minimal fix.",
	'- Style nits, hypothetical refactors, unverified speculation, and missing tests (unless a test is broken or explicitly required by the target contract) MUST NOT trigger `FIX_FIRST`. Either omit them or record them with `severity: "note"`.',
	"- Reserve `RETHINK` for fundamental architectural or design mismatches where local patches cannot fix the problem.",
	"- Verify every file path and line number directly against the files before reporting.",
	"",
	"Return a JSON object strictly matching:",
	'{"verdict": "SHIP" | "FIX_FIRST" | "RETHINK", "summary": string, "findings": [{"severity": "blocking" | "note", "file": string, "line": number, "issue": string, "scenario": string, "fix": string}]}',
].join("\n");

type Json = Record<string, unknown>;

function fail(message: string, code = 1): never {
	process.stderr.write(`goldfish-audit: ${message}\n`);
	process.exit(code);
}

function parseArgs(argv: string[]) {
	const targets: string[] = [];
	let kind = "";
	let base: string | undefined;
	let checkFile: string | undefined;
	let cwd = process.cwd();
	for (let i = 0; i < argv.length; i++) {
		const raw = argv[i];
		if (raw === "-h" || raw === "--help") {
			process.stdout.write(`${USAGE}\n`);
			process.exit(0);
		}
		const eq = raw.indexOf("=");
		const flag = eq >= 0 ? raw.slice(0, eq) : raw;
		const value = eq >= 0 ? raw.slice(eq + 1) : argv[++i];
		if (value === undefined) fail(`${flag} requires a value`, 2);
		if (flag === "--kind") kind = value;
		else if (flag === "--target") targets.push(value);
		else if (flag === "--base") base = value.trim() || undefined;
		else if (flag === "--check-file") checkFile = value;
		else if (flag === "--cwd") cwd = resolve(value);
		else fail(`unknown argument: ${raw}`, 2);
	}
	if (!KINDS.includes(kind)) fail("--kind must be one of: design, code, repo", 2);
	if (targets.length === 0) fail("at least one --target is required", 2);
	if (!existsSync(cwd) || !statSync(cwd).isDirectory()) fail(`cwd is not a directory: ${cwd}`, 2);
	if (base?.startsWith("-")) fail("--base must not start with '-'", 2);
	return { kind, targets, base, checkFile, cwd };
}

function git(cwd: string, args: string[]): string {
	const res = spawnSync("git", ["-C", cwd, ...args], { encoding: "utf8", timeout: 15_000, maxBuffer: 4 * 1024 * 1024 });
	return res.status === 0 ? (res.stdout ?? "").trimEnd() : "";
}

function snapshot(cli: ReturnType<typeof parseArgs>) {
	const targets = cli.targets.map(target => resolve(cli.cwd, target));
	for (const [i, target] of targets.entries()) if (!existsSync(target)) fail(`target does not exist: ${cli.targets[i]}`);
	const dirs = [...new Set(targets.map(target => (statSync(target).isDirectory() ? target : dirname(target))))];
	const root = process.env.XDG_RUNTIME_DIR ? join(process.env.XDG_RUNTIME_DIR, "agent") : "/tmp";
	const snapDir = join(root, `goldfish-${randomBytes(6).toString("hex")}`);
	mkdirSync(snapDir, { recursive: true, mode: 0o700 });
	const files: string[] = [];
	const save = (name: string, body: string) => {
		const file = join(snapDir, name);
		writeFileSync(file, body, "utf8");
		files.push(file);
		return file;
	};
	const repos = [...new Set(dirs.map(dir => git(dir, ["rev-parse", "--show-toplevel"])).filter(Boolean))];
	for (const [i, repo] of repos.entries()) {
		const ref = cli.base ?? "HEAD";
		const status = git(repo, ["status", "--short", "--branch"]);
		if (status) save(`git-status-${i}.txt`, `repo: ${repo}\n${status}\n`);
		const stat = git(repo, ["diff", "--stat", ref]) || git(repo, ["diff", "--stat"]);
		if (stat) save(`git-diff-stat-${i}.txt`, `repo: ${repo}\n${stat}\n`);
		const patch = git(repo, ["diff", ref]) || git(repo, ["diff"]);
		if (patch) save(`git-diff-${i}.patch`, `repo: ${repo}\n${patch.length > MAX_DIFF ? `${patch.slice(0, MAX_DIFF)}\n...[truncated]` : patch}\n`);
	}
	let check: string | undefined;
	if (cli.checkFile) {
		const source = resolve(cli.cwd, cli.checkFile);
		if (!existsSync(source) || statSync(source).isDirectory()) fail(`check file does not exist: ${cli.checkFile}`);
		const body = readFileSync(source, "utf8").trimEnd();
		check = save("check.txt", `${body.length > MAX_CHECK ? `...[truncated]\n${body.slice(-MAX_CHECK)}` : body}\n`);
	}
	const prompt = [
		`Audit kind: ${cli.kind}`,
		"Targets:",
		...targets.map(target => `- ${target}`),
		...(files.length ? ["Snapshots:", ...files.map(file => `- ${file}`)] : []),
		...(check ? [`Check output: ${check}`] : []),
	].join("\n");
	return { snapDir, dirs, prompt };
}

function advisorModel(): string {
	try {
		const parsed = Bun.YAML.parse(readFileSync(join(homedir(), ".omp", "agent", "config.yml"), "utf8")) as Json;
		const advisor = (parsed?.modelRoles as Json | undefined)?.advisor;
		if (typeof advisor === "string" && advisor.trim()) return advisor.trim();
	} catch {}
	return FALLBACK_ADVISOR;
}

function parseVerdict(raw: string): Json | undefined {
	const text = raw.trim();
	const candidates = [text, /```(?:json)?\s*([\s\S]*?)```/.exec(text)?.[1], text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1)];
	for (const candidate of candidates) {
		try {
			const data = candidate ? JSON.parse(candidate) : undefined;
			if (data && typeof data === "object" && VERDICTS.includes(data.verdict)) return data;
		} catch {}
	}
	return undefined;
}

function normalize(data: Json, model: string) {
	const str = (value: unknown) => (typeof value === "string" ? value.trim() : "");
	const findings = (Array.isArray(data.findings) ? data.findings : [])
		.filter((item): item is Json => Boolean(item) && typeof item === "object")
		.map(item => ({
			severity: item.severity === "blocking" ? "blocking" : "note",
			file: str(item.file),
			line: Math.max(0, Math.floor(Number(item.line)) || 0),
			issue: str(item.issue),
			scenario: str(item.scenario),
			fix: str(item.fix),
		}));
	const blocked = findings.some(f => f.severity === "blocking" && f.file && f.scenario);
	const verdict = data.verdict === "FIX_FIRST" && !blocked ? "SHIP" : data.verdict;
	return { verdict, summary: str(data.summary), findings, model };
}

async function main(): Promise<void> {
	const cli = parseArgs(process.argv.slice(2));
	const snap = snapshot(cli);
	const config = join(dirname(snap.snapDir), `goldfish-cfg-${randomBytes(6).toString("hex")}.yml`);
	try {
		writeFileSync(config, `${JSON.stringify(OVERLAY)}\n`, { encoding: "utf8", mode: 0o600 });
		const model = advisorModel();
		const ext = join(homedir(), ".omp", "agent", "ext");
		const auth = ["crest-auth.ts", "crest-reroute.ts"].map(name => join(ext, name)).filter(file => existsSync(file));
		const env = Object.fromEntries(
			Object.entries(process.env).filter(([key]) => key !== "OMP_BOT_NAME" && key !== "OMP_BOT_MEMORY" && !key.startsWith("OPTCHAT_")),
		);
		const child = Bun.spawn(
			[
				process.env.OMP_HELPER_BIN || "omp",
				"--no-session",
				"--no-context-files",
				"--no-extensions",
				...auth.flatMap(file => ["-e", file]),
				"--no-skills",
				"--no-rules",
				"--no-lsp",
				"--tools=read,grep,find",
				"--model",
				model,
				"--thinking=auto",
				"--config",
				config,
				"--add-dir",
				snap.snapDir,
				...snap.dirs.flatMap(dir => ["--add-dir", dir]),
				"--system-prompt",
				PROMPT,
				"-p",
				snap.prompt,
			],
			{ cwd: cli.cwd, env, stdin: "ignore", stdout: "pipe", stderr: "pipe" },
		);
		const forward = (signal: NodeJS.Signals) => () => child.kill(signal);
		process.on("SIGTERM", forward("SIGTERM"));
		process.on("SIGINT", forward("SIGINT"));
		const [stdout, stderr, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
		if (code !== 0) throw new Error(`omp exited ${code}: ${stderr.trim() || stdout.trim().slice(0, 400)}`);
		const data = parseVerdict(stdout);
		if (!data) throw new Error(`malformed audit output: ${stderr.trim() || stdout.trim().slice(0, 400) || "empty output"}`);
		process.stdout.write(`${JSON.stringify(normalize(data, model))}\n`);
	} finally {
		rmSync(snap.snapDir, { recursive: true, force: true });
		rmSync(config, { force: true });
	}
}

main().catch(error => fail(error instanceof Error ? error.message : String(error)));
