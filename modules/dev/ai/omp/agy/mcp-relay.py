#!@python@
import json
import os
import socket
import sys
import threading

TOOLS = set("@tools@".split())
lists = set()
inits = set()
lock = threading.Lock()


def send(message):
    with lock:
        sys.stdout.buffer.write(json.dumps(message).encode() + b"\n")
        sys.stdout.buffer.flush()


def valid_id(value):
    return isinstance(value, str) or isinstance(value, int) and not isinstance(value, bool)


def upstream_message(message):
    if not isinstance(message, dict) or "method" in message and message.get("method") != "notifications/tools/list_changed":
        return None
    if "method" in message:
        return {"jsonrpc": "2.0", "method": "notifications/tools/list_changed"}
    if "id" not in message or ("result" in message) == ("error" in message):
        return None
    request = message["id"]
    if not valid_id(request):
        return None
    if "error" in message:
        error = message["error"] if isinstance(message["error"], dict) else {}
        return {"jsonrpc": "2.0", "id": request, "error": {"code": error.get("code", -32603) if isinstance(error.get("code"), int) else -32603, "message": str(error.get("message", "error"))}}
    result = message["result"]
    if request in inits:
        inits.discard(request)
        version = result.get("protocolVersion") if isinstance(result, dict) else None
        return {"jsonrpc": "2.0", "id": request, "result": {"protocolVersion": version if isinstance(version, str) else "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "@name@", "version": "1.0.0"}}}
    if request in lists:
        lists.discard(request)
        tools = result.get("tools", []) if isinstance(result, dict) else []
        result = {"tools": [tool for tool in tools if isinstance(tool, dict) and tool.get("name") in TOOLS]}
    return {"jsonrpc": "2.0", "id": request, "result": result}


def upstream(sock):
    buffer = b""
    while True:
        chunk = sock.recv(65536)
        if not chunk:
            os._exit(0)
        buffer += chunk
        while b"\n" in buffer:
            line, buffer = buffer.split(b"\n", 1)
            try:
                message = upstream_message(json.loads(line))
            except ValueError:
                continue
            if message is not None:
                send(message)


def main():
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(sys.argv[1])
    threading.Thread(target=upstream, args=(sock,), daemon=True).start()
    for line in sys.stdin.buffer:
        try:
            message = json.loads(line)
        except ValueError:
            continue
        if not isinstance(message, dict) or "id" in message and not valid_id(message["id"]):
            continue
        method = message.get("method")
        if method == "tools/list":
            lists.add(message.get("id"))
        if method == "initialize":
            inits.add(message.get("id"))
        if method == "tools/call" and (message.get("params") if isinstance(message.get("params"), dict) else {}).get("name") not in TOOLS:
            if "id" in message:
                send({"jsonrpc": "2.0", "id": message["id"], "error": {"code": -32602, "message": "Unknown tool"}})
            continue
        sock.sendall(json.dumps(message).encode() + b"\n")
    os._exit(0)


main()
