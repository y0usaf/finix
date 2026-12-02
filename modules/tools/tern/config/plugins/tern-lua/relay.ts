import { createServer, type Socket } from "node:net";
import { chmodSync, existsSync, mkdirSync, unlinkSync } from "node:fs";
import { join } from "node:path";

const rawKey = (process.argv[2] || "main").trim();
const winKey = /^[A-Za-z0-9._-]+$/.test(rawKey) && !rawKey.startsWith(".") && !rawKey.includes("..") ? rawKey.slice(0, 48) : "main";
const runDir = process.env.TERN_LUA_RUNTIME_DIR || join(process.env.XDG_RUNTIME_DIR || "/tmp", "tern-lua");
mkdirSync(runDir, { recursive: true });
try { chmodSync(runDir, 0o700); } catch {}
const sockPath = join(runDir, `win-${winKey}.sock`);
if (existsSync(sockPath)) { try { unlinkSync(sockPath); } catch {} }

let seq = 0;
const pending = new Map<string, { sock: Socket; origId: string; timer: ReturnType<typeof setTimeout> }>();

const server = createServer(sock => {
	let buf = "";
	sock.on("data", chunk => {
		buf += chunk.toString("utf8");
		let nl = buf.indexOf("\n");
		while (nl !== -1) {
			const line = buf.slice(0, nl).replace(/\r$/, "");
			buf = buf.slice(nl + 1);
			if (line) {
				try {
					const req = JSON.parse(line) as Record<string, unknown>;
					const rid = `b${++seq}`;
					const origId = String(req.id || rid);
					const timeoutMs = typeof req.timeout_ms === "number" ? Math.min(125_000, req.timeout_ms + 5000) : 35_000;
					const timer = setTimeout(() => {
						if (pending.delete(rid) && sock.writable) {
							sock.write(`${JSON.stringify({ v: 1, id: origId, ok: false, text: "tern bridge timeout" })}\n`);
						}
					}, timeoutMs);
					timer.unref();
					pending.set(rid, { sock, origId, timer });
					process.stdout.write(`${JSON.stringify({ ...req, id: rid })}\n`);
				} catch {}
			}
			nl = buf.indexOf("\n");
		}
	});
});

server.listen(sockPath, () => {
	try { chmodSync(sockPath, 0o600); } catch {}
	process.stdout.write(`${JSON.stringify({ v: 1, type: "ready", sockPath })}\n`);
});

const cleanup = () => {
	try { server.close(); } catch {}
	try { unlinkSync(sockPath); } catch {}
	process.exit(0);
};
process.on("SIGTERM", cleanup);
process.on("SIGINT", cleanup);

const reader = Bun.stdin.stream().getReader();
const dec = new TextDecoder();
let inBuf = "";
try {
	while (true) {
		const { done, value } = await reader.read();
		if (done) break;
		inBuf += dec.decode(value, { stream: true });
		let nl = inBuf.indexOf("\n");
		while (nl !== -1) {
			const line = inBuf.slice(0, nl).replace(/\r$/, "");
			inBuf = inBuf.slice(nl + 1);
			if (line) {
				try {
					const res = JSON.parse(line) as { id?: string; ok?: boolean; text?: string; images?: string[] };
					if (res.id) {
						const p = pending.get(res.id);
						if (p) {
							clearTimeout(p.timer);
							pending.delete(res.id);
							if (p.sock.writable) {
								p.sock.write(`${JSON.stringify({ v: 1, id: p.origId, ok: res.ok !== false, text: res.text || "", images: res.images || [] })}\n`);
							}
						}
					}
				} catch {}
			}
			nl = inBuf.indexOf("\n");
		}
	}
} finally {
	cleanup();
}
