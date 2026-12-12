"""Copy every Supabase Storage object to a local folder, read-only, with a sha256 manifest.

Environment: SBURL (project URL), SBKEY (service-role key, never printed), OUTDIR (destination folder).
Private buckets must be read through /storage/v1/object/authenticated/<bucket>/<path>; the un-prefixed /storage/v1/object/<bucket>/<path> route
serves PUBLIC buckets only and answers HTTP 400 ("Bucket not found") for a private one. Every INAIVO bucket is private.
Errors print the HTTP status, the request path and the server's own error text (the key is scrubbed from anything printed); nothing else.
"""
import hashlib
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

base, key, out = os.environ["SBURL"].strip().rstrip("/"), os.environ["SBKEY"].strip(), os.environ["OUTDIR"]
_local_ok = os.environ.get("STORAGE_COPY_ALLOW_LOCAL") == "1" and base.startswith("http://127.0.0.1:")   # self-test against a loopback stand-in only
if not _local_ok and (not base.startswith("https://") or not base.split("/")[2].endswith(".supabase.co") or base.count("/") != 2):
    sys.exit("ABORT: SBURL must look like https://<project-ref>.supabase.co (no path, no /rest/v1, no dashboard URL)")
H = {"Authorization": "Bearer " + key, "apikey": key}


def scrub(s: str) -> str:
    return s.replace(key, "<key>") if key else s


def call(path, body=None, raw=False):
    r = urllib.request.Request(base + path, headers={**H, "content-type": "application/json"},
                               data=json.dumps(body).encode() if body is not None else None, method="POST" if body is not None else "GET")
    try:
        with urllib.request.urlopen(r, timeout=120) as resp:
            d = resp.read()
    except urllib.error.HTTPError as e:
        txt = scrub(e.read(400).decode("utf-8", "replace")).replace("\n", " ")
        sys.exit(f"FAILED: HTTP {e.code} on {r.get_method()} {urllib.parse.unquote(path)} -> {txt}")
    except urllib.error.URLError as e:
        sys.exit(f"FAILED: cannot reach {base}: {scrub(str(e.reason))}")
    return d if raw else json.loads(d)


manifest, total = [], 0
buckets = call("/storage/v1/bucket")
print(f"buckets found: {len(buckets)} ({', '.join(b['name'] for b in buckets)})")
for b in buckets:
    q = urllib.parse.quote(b["name"], safe="")

    def walk(prefix):
        # offset paging so a folder with more than 1000 entries is still complete
        off = 0
        while True:
            page = call(f"/storage/v1/object/list/{q}", {"prefix": prefix, "limit": 1000, "offset": off, "sortBy": {"column": "name", "order": "asc"}})
            for o in page:
                p = prefix + o["name"]
                if o.get("id") is None:
                    yield from walk(p + "/")
                else:
                    yield p
            if len(page) < 1000:
                return
            off += 1000

    for p in walk(""):
        data = call(f"/storage/v1/object/authenticated/{q}/{urllib.parse.quote(p, safe='/')}", raw=True)
        dest = os.path.join(out, b["name"], p)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb") as fh:
            fh.write(data)
        total += len(data)
        manifest.append({"bucket": b["name"], "path": p, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()})
os.makedirs(out, exist_ok=True)
with open(os.path.join(out, "manifest.json"), "w") as fh:
    fh.write(json.dumps(manifest, indent=1))
print(f"STORAGE COPY: {len(manifest)} objects, {total} bytes, manifest.json written (sha256 per object)")
