#!/usr/bin/env python3
"""Argutara site server: static /play + 301 /craft -> /play."""
import http.server, os
os.chdir(os.path.dirname(os.path.abspath(__file__)))
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/craft" or self.path.startswith("/craft/"):
            target = "/play" + self.path[len("/craft"):]
            self.send_response(301)
            self.send_header("Location", target)
            self.end_headers()
            return
        super().do_GET()
    def do_HEAD(self):
        if self.path == "/craft" or self.path.startswith("/craft/"):
            target = "/play" + self.path[len("/craft"):]
            self.send_response(301)
            self.send_header("Location", target)
            self.end_headers()
            return
        super().do_HEAD()
if __name__ == "__main__":
    http.server.ThreadingHTTPServer(("127.0.0.1", 3020), Handler).serve_forever()
