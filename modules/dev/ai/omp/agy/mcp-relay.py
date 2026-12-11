#!@python@
import json
import os
import socket
import sys
import threading

TOOLS = set("@tools@".split())
lists = set()
lock = threading.Lock()


def send(message):
    with lock:
        sys.stdout.buffer.write(json.dumps(message).encode() + b"\n")
        sys.stdout.buffer.flush()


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
                message = json.loads(line)
            except ValueError:
                continue
            if message.get("id") in lists and isinstance(message.get("result"), dict):
                lists.discard(message.get("id"))
                message["result"]["tools"] = [tool for tool in message["result"].get("tools", []) if isinstance(tool, dict) and tool.get("name") in TOOLS]
            send(message)


def main():
    sock = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
    threading.Thread(target=upstream, args=(sock,), daemon=True).start()
    for line in sys.stdin.buffer:
        try:
            message = json.loads(line)
        except ValueError:
            continue
        if not isinstance(message, dict):
            continue
        if message.get("method") == "tools/list":
            lists.add(message.get("id"))
        if message.get("method") == "tools/call" and (message.get("params") or {}).get("name") not in TOOLS:
            if "id" in message:
                send({"jsonrpc": "2.0", "id": message["id"], "error": {"code": -32602, "message": "Unknown tool"}})
            continue
        sock.sendall(json.dumps(message).encode() + b"\n")
    os._exit(0)


main()
