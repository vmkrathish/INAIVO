"""The development-only local image source: guarded by config, served only to loopback with a signed short-lived link,
reads only real images from a folder outside the repo, and links them to the right product / user / logo. Synthetic images only."""
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings, get_settings
from app.core.db import session_factory, set_context
from app.core.errors import AppError
from tests.conftest import osql

PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64
JPG = b"\xff\xd8\xff\xe0" + b"\x00" * 64


@pytest.fixture
def images(tmp_path, monkeypatch):
    """A local image folder (outside the repo) switched on for one test."""
    root = tmp_path / "exported"
    for b in ("product-images", "user-avatars", "agency-assets"):
        (root / b).mkdir(parents=True)
    monkeypatch.setenv("LOCAL_IMAGE_DIR", str(root))
    get_settings.cache_clear()
    yield root
    monkeypatch.delenv("LOCAL_IMAGE_DIR", raising=False)
    get_settings.cache_clear()


def _app():
    from app.api.v1 import dev_files
    from app.main import create_app
    app = create_app()   # the real app, with its own error handling; the dev route is added by hand because LOCAL_IMAGE_DIR was unset when the router was built
    app.include_router(dev_files.router, prefix="/api/v1")
    return app


def _from(host: str) -> TestClient:
    """A client whose requests arrive from this address (this Starlette's TestClient cannot set it)."""
    app = _app()

    async def asgi(scope, receive, send):
        if scope["type"] == "http":
            scope["client"] = (host, 5000)
        await app(scope, receive, send)
    return TestClient(asgi)


def test_the_setting_must_be_absolute_outside_git_and_never_in_production(tmp_path):
    base = dict(jwt_secret="x" * 40, database_url="postgresql://inaivo_app:p@localhost/db")
    assert Settings(**base, local_image_dir=str(tmp_path)).local_image_dir == str(tmp_path)
    with pytest.raises(ValueError, match="absolute"):
        Settings(**base, local_image_dir="images")
    repo = Path(__file__).resolve().parents[2]
    with pytest.raises(ValueError, match="outside any Git repository"):
        Settings(**base, local_image_dir=str(repo / "images"))
    with pytest.raises(ValueError, match="development-only"):
        Settings(**base, env="production", local_image_dir=str(tmp_path))


def test_nothing_is_served_when_the_folder_is_not_configured(monkeypatch):
    monkeypatch.delenv("LOCAL_IMAGE_DIR", raising=False)
    get_settings.cache_clear()
    from app.storage.local_files import LocalFileStorage, enabled
    assert not enabled()
    with pytest.raises(AppError):
        LocalFileStorage()


def test_a_signed_link_serves_the_real_image_to_loopback_only(images):
    from app.storage.local_files import LocalFileStorage
    (images / "product-images" / "p").mkdir()
    (images / "product-images" / "p" / "a.png").write_bytes(PNG)
    url = LocalFileStorage().signed_download_url("product-images", "p/a.png")
    local, other = _from("127.0.0.1"), _from("203.0.113.9")
    r = local.get(url)
    assert r.status_code == 200 and r.content == PNG and r.headers["content-type"] == "image/png"
    assert other.get(url).status_code == 404                                            # not loopback
    assert local.get(url.replace("sig=", "sig=0")).status_code == 403                  # tampered
    assert local.get(url.split("?")[0]).status_code == 403                             # unsigned
    from app.storage.local_files import sign
    old = int(time.time()) - 5
    assert local.get(f"/api/v1/dev-files/product-images/p/a.png?exp={old}&sig={sign('product-images', 'p/a.png', old)}").status_code == 403   # expired


def test_it_cannot_leave_the_folder_or_serve_a_non_image(images, tmp_path):
    from app.storage.local_files import LocalFileStorage, resolve, sign
    (tmp_path / "secret.png").write_bytes(PNG)                                          # next to the folder, not inside it
    (images / "product-images" / "notes.png").write_text("not an image")
    assert resolve("product-images", "../../secret.png") is None
    assert resolve("../exported", "product-images/notes.png") is None
    local = _from("127.0.0.1")
    exp = int(time.time()) + 60
    assert local.get(f"/api/v1/dev-files/product-images/notes.png?exp={exp}&sig={sign('product-images', 'notes.png', exp)}").status_code == 415
    st = LocalFileStorage()
    assert st.signed_download_urls("product-images", ["notes.png", "gone.png"], 60)["gone.png"] is None   # a missing file is "missing": the app shows initials
    for call in (lambda: st.signed_upload_url("product-images", "x"), lambda: st.delete("product-images", "x")):
        with pytest.raises(AppError) as e:
            call()
        assert e.value.detail["code"] == "LOCAL_IMAGES_READ_ONLY"


def test_linking_attaches_each_image_to_its_own_product_user_and_logo_and_skips_the_rest(images, world):
    from app.local_images import link_images
    code = osql("select product_code from products where id = :i", i=world.product)[0][0]
    (images / "product-images").joinpath("one.png").write_bytes(PNG)
    (images / "user-avatars").joinpath("face.jpg").write_bytes(JPG)
    (images / "product-images").joinpath("fake.png").write_bytes(b"GIF89a-not-allowed")
    (images / "product-images").joinpath("wrongext.jpg").write_bytes(PNG)
    prod_user = "11111111-1111-4111-8111-111111111111"
    items = [
        {"entity": "product", "product_code": code, "bucket": "product-images", "path": "one.png"},
        {"entity": "product", "product_code": code, "bucket": "product-images", "path": "fake.png"},
        {"entity": "product", "product_code": code, "bucket": "product-images", "path": "wrongext.jpg"},
        {"entity": "product", "product_code": code, "bucket": "product-images", "path": "absent.png"},
        {"entity": "product", "product_code": "NO-SUCH-CODE", "bucket": "product-images", "path": "one.png"},
        {"entity": "product", "product_code": code, "bucket": "user-avatars", "path": "face.jpg"},          # wrong bucket for a product
        {"entity": "user_avatar", "production_user_id": prod_user, "bucket": "user-avatars", "path": "face.jpg"},
    ]

    def run(avatar_map):
        db = session_factory()()
        db.info.update(auth=True)
        set_context(db, user_id=world.admin, role="ADMIN")
        try:
            rep = link_images(db, world.admin, items, avatar_map)
            db.commit()
            return rep
        finally:
            db.close()

    rep = run({})                                                                        # no matching id and no avatar map: the avatar is never guessed
    reasons = dict((lbl, why) for lbl, why in rep.skipped)
    assert len(rep.linked) == 1 and any("avatar-map" in w for w in reasons.values())
    fid = osql("select image_file_id from products where id = :i", i=world.product)[0][0]
    row = osql("select bucket_name, object_path, mime_type, upload_status, visibility, entity_id from file_assets where id = :f", f=fid)[0]
    assert tuple(row)[:5] == ("product-images", "one.png", "image/png", "UPLOADED", "PRIVATE") and row[5] == world.product
    assert osql("select avatar_file_id from users where id = :u", u=world.salesman)[0][0] is None            # initials fallback stays

    rep = run({prod_user: world.users["salesman"]})
    assert osql("select avatar_file_id from users where id = :u", u=world.salesman)[0][0] is not None
    assert osql("select avatar_file_id from users where id = :u", u=world.cust_user1)[0][0] is None          # nobody else touched
    assert osql("select image_file_id from products where id = :i", i=world.product)[0][0] == fid           # idempotent: same asset reused


def test_the_invoice_pdf_can_fetch_the_logo_through_the_local_source(images):
    """The invoice PDF reads the agency logo with storage.get_signed(signed_download_url(...)). With the local image source that must return the file's bytes, so a local PDF carries
    the real logo; a tampered or expired link returns nothing (the PDF then simply has no logo)."""
    from app.storage.local_files import LocalFileStorage
    (images / "agency-assets" / "logo").mkdir()
    (images / "agency-assets" / "logo" / "mark.png").write_bytes(PNG)
    st = LocalFileStorage()
    url = st.signed_download_url("agency-assets", "logo/mark.png")
    r = st.get_signed(url)
    assert r.status_code == 200 and r.content == PNG
    assert st.get_signed(url[:-4] + "0000").status_code == 404            # tampered signature
    assert st.get_signed("https://example.com/x").status_code == 404      # only this API's own links
    with pytest.raises(AppError):
        st.signed_download_url("agency-assets", "logo/missing.png")


# ---- the read-only exporter ---------------------------------------------------------------------------------------------------------------------------------------
def _manifest(tmp_path):
    import json
    f = tmp_path / "manifest.json"
    f.write_text(json.dumps({"images": [
        {"entity": "agency_logo", "bucket": "agency-assets", "path": "logo/a.webp"},
        {"entity": "product", "product_code": "X", "bucket": "product-images", "path": "product/b.png"},
        {"entity": "product", "product_code": "Y", "bucket": "invoice-pdfs", "path": "x/y.png"},       # a bucket that is not an image bucket
        {"entity": "product", "product_code": "Z", "bucket": "product-images", "path": "../escape.png"}]}))
    return f


def test_the_exporter_only_reads_listed_images_and_never_prints_the_key(images, tmp_path, monkeypatch, capsys):
    import httpx
    from app import cli
    seen = []
    WEBP = b"RIFF\x00\x00\x00\x00WEBP" + b"\x00" * 32

    def handler(req: httpx.Request) -> httpx.Response:
        seen.append((req.method, str(req.url)))
        return httpx.Response(200, content=WEBP if req.url.path.endswith("a.webp") else b"not an image")
    real = httpx.Client
    monkeypatch.setattr(httpx, "Client", lambda **kw: real(transport=httpx.MockTransport(handler), **kw))
    monkeypatch.setenv("SUPABASE_URL", "https://abcdefgh.supabase.co")
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", "SECRET-KEY-VALUE")
    assert cli.main(["cli", "export-local-images", "--manifest", str(_manifest(tmp_path))]) == 1      # one listed file is not a real image
    out = capsys.readouterr()
    assert "SECRET-KEY-VALUE" not in out.out + out.err
    assert [m for m, _ in seen] == ["GET", "GET"]                                   # only reads; the bad bucket and the ../ path were never requested
    assert all("/storage/v1/object/authenticated/" in u for _, u in seen)
    assert (images / "agency-assets" / "logo" / "a.webp").read_bytes() == WEBP
    assert not (images / "product-images" / "product" / "b.png").exists() and not list(tmp_path.glob("escape.png"))


def test_the_exporter_refuses_a_key_destination_that_is_not_a_supabase_project(images, tmp_path, monkeypatch, capsys):
    from app import cli
    monkeypatch.setenv("SUPABASE_URL", "https://evil.example.com")
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", "SECRET-KEY-VALUE")
    assert cli.main(["cli", "export-local-images", "--manifest", str(_manifest(tmp_path))]) == 2
    monkeypatch.delenv("SUPABASE_SERVICE_ROLE_KEY")
    assert cli.main(["cli", "export-local-images", "--manifest", str(_manifest(tmp_path))]) == 2
    assert "SECRET-KEY-VALUE" not in capsys.readouterr().out


# ---- running the local app against the real Supabase images, read-only -----------------------------------------------------------------------------------------------
def test_read_only_supabase_mode_can_sign_downloads_and_nothing_else(monkeypatch):
    import httpx
    from app.storage import supabase as sb
    seen = []

    def handler(req: httpx.Request) -> httpx.Response:
        seen.append((req.method, req.url.path))
        return httpx.Response(200, json={"signedURL": "/object/sign/agency-assets/logo/a.webp?token=T"})
    monkeypatch.setenv("SUPABASE_URL", "https://abcdefgh.supabase.co")
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", "sb_secret_dummy")
    monkeypatch.setenv("LOCAL_STORAGE_READONLY", "true")
    get_settings.cache_clear()
    monkeypatch.setattr(sb, "shared_client", lambda: httpx.Client(transport=httpx.MockTransport(handler)))
    try:
        st = sb.get_storage()
        assert isinstance(st, sb.ReadOnlySupabaseStorage)
        assert st.signed_download_url("agency-assets", "logo/a.webp").startswith("https://abcdefgh.supabase.co/storage/v1/object/sign/")
        for refused in (lambda: st.signed_upload_url("agency-assets", "x"), lambda: st.delete("agency-assets", "x"), lambda: st.put_signed("u", b"x", "image/png"),
                        lambda: st.ensure_bucket(None), lambda: st.list_buckets(), lambda: st.object_info("agency-assets", "x")):
            with pytest.raises(AppError) as e:
                refused()
            assert e.value.detail["code"] == "LOCAL_STORAGE_READ_ONLY"
        assert seen == [("POST", "/storage/v1/object/sign/agency-assets/logo/a.webp")]      # one signing request; the refused calls never reached Supabase
    finally:
        monkeypatch.delenv("LOCAL_STORAGE_READONLY"); get_settings.cache_clear()


def test_read_only_supabase_mode_is_refused_in_production():
    base = dict(jwt_secret="x" * 40, database_url="postgresql://inaivo_app:p@localhost/db")
    assert Settings(**base, local_storage_readonly=True).local_storage_readonly is True
    with pytest.raises(ValueError, match="development-only"):
        Settings(**base, env="production", local_storage_readonly=True)


def test_logs_never_carry_a_jwt_or_a_new_format_supabase_secret_key():
    from app.core.logging import JsonFormatter
    import logging, json as _json
    fake = "sb_secret_" + "A1b2C3d4E5f6G7h8"                      # made-up value, not a real key
    jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.c2lnbmF0dXJlMTIz"      # made-up JWT
    rec = logging.LogRecord("httpx", logging.INFO, __file__, 1, f"GET https://x.supabase.co/storage/v1/object/sign/b/p?token={jwt} apikey={fake}", None, None)
    out = _json.loads(JsonFormatter().format(rec))["msg"]
    assert fake not in out and jwt not in out and "[redacted-jwt]" in out
