"""An in-memory stand-in for Supabase Storage, used through httpx.MockTransport. It follows the request shapes the Storage REST API documents."""
import httpx

from app.storage.supabase import BUCKETS, SupabaseStorage

UPLOAD_TOKEN, DOWNLOAD_TOKEN = "upload-token", "download-token"


class Fake:
    def __init__(self, buckets: dict | None = None):
        self.calls, self.objects, self.data = [], {}, {}
        self.buckets = buckets if buckets is not None else {b: {"id": b, "name": b, "public": False} for b in BUCKETS}
        self.storage = SupabaseStorage(client=httpx.Client(transport=httpx.MockTransport(self.handle)))

    def handle(self, request: httpx.Request) -> httpx.Response:
        self.calls.append((request.method, request.url.path, dict(request.headers)))
        path = request.url.path.replace("/storage/v1", "")
        token = request.url.params.get("token")
        if path == "/bucket":
            if request.method == "GET":
                return httpx.Response(200, json=list(self.buckets.values()))
            body = __import__("json").loads(request.content)
            self.buckets[body["id"]] = {"id": body["id"], "name": body["id"], "public": body.get("public", False)}
            return httpx.Response(200, json={"name": body["id"]})
        if path.startswith("/object/upload/sign/"):
            key = path.replace("/object/upload/sign/", "")
            if request.method == "POST":
                return httpx.Response(200, json={"url": path + f"?token={UPLOAD_TOKEN}"})
            if token != UPLOAD_TOKEN:
                return httpx.Response(401, json={"error": "invalid token"})
            ctype = request.headers.get("content-type", "")
            self.objects[key] = {"size": len(request.content), "content_type": ctype}
            self.data[key] = request.content
            return httpx.Response(200, json={"Key": key})
        if path.startswith("/object/sign/") and request.method == "POST" and b'"paths"' in request.content:
            bucket = path.replace("/object/sign/", "")
            paths = __import__("json").loads(request.content)["paths"]
            return httpx.Response(200, json=[{"path": p, "signedURL": f"/object/sign/{bucket}/{p}?token={DOWNLOAD_TOKEN}"} if f"{bucket}/{p}" in self.data
                                             else {"path": p, "signedURL": None, "error": "Object not found"} for p in paths])
        if path.startswith("/object/sign/"):
            key = path.replace("/object/sign/", "")
            if request.method == "POST":
                return httpx.Response(200, json={"signedURL": path + f"?token={DOWNLOAD_TOKEN}"})
            if token != DOWNLOAD_TOKEN or key not in self.data:
                return httpx.Response(400, json={"error": "invalid signature or object missing"})
            return httpx.Response(200, content=self.data[key])
        if path.startswith("/object/list/"):
            bucket = path.replace("/object/list/", "")
            body = __import__("json").loads(request.content)
            items = []
            for key, meta in self.objects.items():
                b, _, rest = key.partition("/")
                folder, _, name = rest.rpartition("/")
                if b == bucket and folder == body.get("prefix", "") and (not body.get("search") or body["search"] in name):
                    items.append({"name": name, "metadata": {"size": meta["size"], "mimetype": meta["content_type"]}})
            return httpx.Response(200, json=items)
        if request.method == "DELETE" and path.startswith("/object/"):
            bucket = path.replace("/object/", "")
            for prefix in __import__("json").loads(request.content).get("prefixes", []):
                self.objects.pop(f"{bucket}/{prefix}", None)
                self.data.pop(f"{bucket}/{prefix}", None)
            return httpx.Response(200, json=[])
        return httpx.Response(500)
