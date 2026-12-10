#!/usr/bin/env python3
"""Mock OpenAI-compatible SSE server for shiibby OAI provider verification.

GET  /v1/models        → model list (probe)
POST /v1/chat/completions → SSE stream: thinking headers, 3 chunks, [DONE]
Listens on 127.0.0.1:8765.
"""
import json
from http.server import BaseHTTPRequestHandler, HTTPServer

MODELS = {"object": "list", "data": [{"id": "mock-model", "object": "model", "owned_by": "mock"}]}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path.endswith("/models"):
            body = json.dumps(MODELS).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        payload = json.loads(self.rfile.read(length) or b"{}")
        model = payload.get("model", "mock-model")
        user_msg = ""
        for m in payload.get("messages", []):
            if m.get("role") == "user":
                user_msg = m.get("content", "")

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()

        def sse(obj):
            self.wfile.write(f"data: {json.dumps(obj)}\n\n".encode())
            self.wfile.flush()

        # chunks echo the request so the test can assert round-trip fidelity
        chunks = [f"MOCK[{model}]:", f" heard: '{user_msg[:40]}'.", " PONG-MOCK"]
        for c in chunks:
            sse({"choices": [{"delta": {"content": c}, "index": 0}]})
        sse({"choices": [{"delta": {}, "index": 0, "finish_reason": "stop"}]})
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()


if __name__ == "__main__":
    HTTPServer(("127.0.0.1", 8765), Handler).serve_forever()
