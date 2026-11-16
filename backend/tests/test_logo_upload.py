"""Agency logo upload: content check, safe replacement, cleanup, roles and the readable storage errors."""
import os

from app.core.config import get_settings
from app.main import app
from app.models import FileAssets
from app.storage.supabase import get_storage, sniff_image
from tests.test_api_access import IMAGE_BYTES, PROFILE, fake, hdr, tok, up, uploaded  # noqa: F401  (fake is a fixture)


def _logo(client, fake, admin, mime="image/png", name="logo.png", data=None):
    b = uploaded(client, fake, admin, purpose="agency_logo", name=name, mime=mime, size=1000)
    if data is not None:
        fake.data[f"{b['bucket']}/{b['path']}"] = data
    return b


def test_sniff_image_reads_the_real_type():
    assert sniff_image(IMAGE_BYTES["image/png"]) == "image/png" and sniff_image(IMAGE_BYTES["image/jpeg"]) == "image/jpeg"
    assert sniff_image(IMAGE_BYTES["image/webp"]) == "image/webp"
    assert sniff_image(b"<svg xmlns='http://www.w3.org/2000/svg'/>") is None and sniff_image(b"%PDF-1.4") is None and sniff_image(b"") is None


def test_a_fake_image_is_refused_and_removed_and_the_profile_is_unchanged(client, world, fake):
    admin = tok(client, world, "admin")
    client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    b = _logo(client, fake, admin, data=b"MZ this is a program, not a picture")
    r = client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": b["fileId"]})
    assert r.status_code == 422 and r.json()["code"] == "INVALID_IMAGE"
    assert f"{b['bucket']}/{b['path']}" not in fake.data  # the bad file is deleted from storage
    assert client.get("/api/v1/agency/profile", headers=hdr(admin)).json()["logoFileId"] is None


def test_declared_type_must_match_the_real_content(client, world, fake):
    admin = tok(client, world, "admin")
    client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    b = _logo(client, fake, admin, mime="image/png", data=IMAGE_BYTES["image/jpeg"])  # a JPEG called .png
    assert client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": b["fileId"]}).status_code == 422


def test_all_three_formats_are_accepted(client, world, fake):
    admin = tok(client, world, "admin")
    client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    for mime, name in (("image/png", "a.png"), ("image/jpeg", "a.jpg"), ("image/webp", "a.webp")):
        b = _logo(client, fake, admin, mime=mime, name=name)
        assert client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": b["fileId"]}).status_code == 200, mime


def test_replacing_deletes_the_old_logo_only_after_the_new_one_is_saved(client, world, fake):
    admin = tok(client, world, "admin")
    client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    first = _logo(client, fake, admin)
    assert client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": first["fileId"]}).status_code == 200
    bad = _logo(client, fake, admin, data=b"not an image")
    assert client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": bad["fileId"]}).status_code == 422
    assert f"{first['bucket']}/{first['path']}" in fake.data  # a failed replacement leaves the current logo untouched
    assert client.get("/api/v1/agency/profile", headers=hdr(admin)).json()["logoFileId"] == first["fileId"]
    second = _logo(client, fake, admin, mime="image/jpeg", name="b.jpg")
    out = client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": second["fileId"]})
    assert out.status_code == 200 and out.json()["logoFileId"] == second["fileId"]
    assert f"{first['bucket']}/{first['path']}" not in fake.data and f"{second['bucket']}/{second['path']}" in fake.data


def test_other_roles_cannot_upload_replace_or_read_a_pending_logo(client, world, fake):
    admin = tok(client, world, "admin")
    client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    b = _logo(client, fake, admin)
    for who in ("office", "salesman", "cust_user1"):
        t = tok(client, world, who)
        assert up(client, t, "agency_logo", "l.png", "image/png").status_code == 403
        assert client.put("/api/v1/agency/logo", headers=hdr(t), json={"fileId": b["fileId"]}).status_code == 403


def test_oversize_and_unsupported_logos_are_refused_with_clear_codes(client, world, fake):
    admin = tok(client, world, "admin")
    r = up(client, admin, "agency_logo", "l.png", "image/png", size=2 * 1024 * 1024 + 1)
    assert r.status_code == 413 and r.json()["code"] == "FILE_TOO_LARGE"
    assert up(client, admin, "agency_logo", "l.png", "image/png", size=2 * 1024 * 1024).status_code == 201
    r = up(client, admin, "agency_logo", "l.gif", "image/gif")
    assert r.status_code == 415 and r.json()["code"] == "UNSUPPORTED_FILE"


def test_abandoned_pending_uploads_are_cleaned_up(client, world, fake):
    from sqlalchemy import create_engine, text
    owner = create_engine(os.environ["MIGRATION_DATABASE_URL"])   # the owner role sees every row (the app role is limited by row-level security)
    admin = tok(client, world, "admin")
    old = up(client, admin, "agency_logo", "l.png", "image/png").json()
    with owner.begin() as c:
        c.execute(text("update file_assets set created_at = created_at - interval '3 hours' where id = :i"), {"i": old["fileId"]})
    up(client, admin, "agency_logo", "l.png", "image/png")
    with owner.connect() as c:
        assert c.execute(text("select count(*) from file_assets where id = :i"), {"i": old["fileId"]}).scalar() == 0


def test_missing_storage_settings_give_a_readable_503_and_the_readiness_flag(client, world, monkeypatch):
    app.dependency_overrides.pop(get_storage, None)
    s = get_settings()
    monkeypatch.setattr(s, "supabase_url", None, raising=False)
    admin = tok(client, world, "admin")
    r = up(client, admin, "agency_logo", "l.png", "image/png")
    assert r.status_code == 503 and r.json()["code"] == "STORAGE_NOT_CONFIGURED" and "administrator" in r.json()["message"]
    assert client.get("/api/v1/health/ready").json()["storage"] == "not_configured"
