"""A CONNECT proxy for PiperQA: serves the fictional site pages from site/<host>/<path>.html for any host."""
import os, socketserver, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "site")

class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        line = self.rfile.readline().decode("latin-1").strip()
        headers = self.read_headers()
        if line.startswith("CONNECT"):
            self.wfile.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
            self.wfile.flush()
            while True:
                request = self.rfile.readline().decode("latin-1").strip()
                if not request:
                    return
                headers = self.read_headers()
                self.serve(request, headers.get("host", ""))
        else:
            self.serve(line, headers.get("host", ""))

    def read_headers(self):
        headers = {}
        while True:
            h = self.rfile.readline().decode("latin-1").strip()
            if not h:
                return headers
            k, _, v = h.partition(":")
            headers[k.strip().lower()] = v.strip()

    def serve(self, request, host):
        parts = request.split(" ")
        path = parts[1] if len(parts) > 1 else "/"
        if path.startswith("http://"):
            path = "/" + path.split("/", 3)[3] if path.count("/") >= 3 else "/"
        host = host.split(":")[0]
        name = path.strip("/") or "index"
        file = os.path.join(ROOT, host, name + ".html")
        if os.path.isfile(file):
            body = open(file, "rb").read(); status = "200 OK"
        else:
            body = b"<html><body><h1>Not found</h1></body></html>"; status = "404 Not Found"
        self.wfile.write(f"HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {len(body)}\r\n\r\n".encode() + body)
        self.wfile.flush()

class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
