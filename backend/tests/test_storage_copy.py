"""scripts/lib/storage_copy.py against a loopback stand-in for Supabase Storage whose buckets are all PRIVATE:
the un-prefixed object route answers HTTP 400 (as the real service does for a private bucket), only /object/authenticated/... serves bytes."""
import hashlib
import json
import os
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "lib" / "storage_copy.py"
KEY = "test-key-should-never-be-printed-0123456789"
FILES = {"product-images": {"a/b one.jpg": b"JPEG-1", "a/c.png": b"PNG-2"}, "agency-assets": {"logo.png": b"LOGO"}}


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="application/json"):
        b = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code); self.send_header("content-type", ctype); self.send_header("content-length", str(len(b))); self.end_headers(); self.wfile.write(b)

    def _auth(self):
        return self.headers.get("Authorization") == "Bearer " + KEY

    def do_GET(self):
        if not self._auth():
            return self._send(401, {"error": "unauthorized"})
        from urllib.parse import unquote
        p = unquote(self.path)
        if p == "/storage/v1/bucket":
            return self._send(200, [{"name": n, "public": False} for n in FILES])
        if p.startswith("/storage/v1/object/authenticated/"):
            b, _, obj = p[len("/storage/v1/object/authenticated/"):].partition("/")
            return self._send(200, FILES[b][obj], "application/octet-stream") if obj in FILES.get(b, {}) else self._send(404, {"error": "not found"})
        if p.startswith("/storage/v1/object/"):   # the public route: private bucket -> 400
            return self._send(400, {"statusCode": "404", "error": "Bucket not found", "message": "Bucket not found"})
        self._send(404, {})

    def do_POST(self):
        if not self._auth():
            return self._send(401, {})
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        b = self.path.rsplit("/", 1)[1]
        prefix, seen, out = body["prefix"], set(), []
        for name in FILES.get(b, {}):
            if name.startswith(prefix):
                rest = name[len(prefix):]
                if "/" in rest:
                    d = rest.split("/")[0]
                    if d not in seen:
                        seen.add(d); out.append({"name": d, "id": None})
                else:
                    out.append({"name": rest, "id": "x"})
        self._send(200, out)


def _run(url, out, key=KEY):
    env = {"PATH": os.environ["PATH"], "SBURL": url, "SBKEY": key, "OUTDIR": str(out), "STORAGE_COPY_ALLOW_LOCAL": "1"}
    return subprocess.run([sys.executable, "-I", str(SCRIPT)], env=env, capture_output=True, text=True)


def test_private_buckets_copy_via_the_authenticated_route(tmp_path):
    srv = HTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        r = _run(f"http://127.0.0.1:{srv.server_port}", tmp_path / "s")
        assert r.returncode == 0, r.stderr + r.stdout
        assert "STORAGE COPY: 3 objects" in r.stdout
        m = json.loads((tmp_path / "s" / "manifest.json").read_text())
        assert {(x["bucket"], x["path"]) for x in m} == {("product-images", "a/b one.jpg"), ("product-images", "a/c.png"), ("agency-assets", "logo.png")}
        assert all(x["sha256"] == hashlib.sha256(FILES[x["bucket"]][x["path"]]).hexdigest() for x in m)
        assert KEY not in r.stdout + r.stderr
    finally:
        srv.shutdown()


def test_an_http_error_reports_status_path_and_server_text_but_never_the_key(tmp_path):
    srv = HTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        r = _run(f"http://127.0.0.1:{srv.server_port}", tmp_path / "s", key="wrong-key-abcdefghijklmnop")
        assert r.returncode != 0
        assert "HTTP 401" in r.stderr and "/storage/v1/bucket" in r.stderr
        assert "wrong-key-abcdefghijklmnop" not in r.stdout + r.stderr
    finally:
        srv.shutdown()


def test_a_wrong_url_shape_is_refused_before_any_request(tmp_path):
    env = {"PATH": os.environ["PATH"], "SBKEY": KEY, "OUTDIR": str(tmp_path)}
    for bad in ("https://supabase.com/dashboard/project/abc", "https://abc.supabase.co/rest/v1", "http://abc.supabase.co", "https://evil.example.com"):
        r = subprocess.run([sys.executable, "-I", str(SCRIPT)], env={**env, "SBURL": bad}, capture_output=True, text=True)
        assert r.returncode != 0 and "ABORT" in (r.stderr + r.stdout), bad
