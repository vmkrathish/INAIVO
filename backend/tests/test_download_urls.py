"""The batched picture-link endpoint: one request for every picture on a screen."""
import uuid

from tests.test_api_access import IMAGE_BYTES, fake, hdr, tok, up  # noqa: F401  (fake is a fixture)


def _file(client, fake, token, purpose="product_image", mime="image/png", name="p.png"):
    b = up(client, token, purpose, name, mime, size=1000).json()
    key = f"{b['bucket']}/{b['path']}"
    fake.objects[key], fake.data[key] = {"size": 1000, "content_type": mime}, IMAGE_BYTES[mime]
    assert client.post(f"/api/v1/files/{b['fileId']}/confirm", headers=hdr(token)).status_code == 200
    return b["fileId"]


def test_batch_returns_a_long_lived_link_per_file_and_lists_the_missing(client, world, fake):
    admin = tok(client, world, "admin")
    a, b = _file(client, fake, admin), _file(client, fake, admin, "agency_logo", name="l.png")      # two different buckets in one request
    ghost = str(uuid.uuid4())
    r = client.get("/api/v1/files/download-urls", params={"ids": f"{a},{b},{ghost},{a}"}, headers=hdr(admin))
    assert r.status_code == 200
    got = {i["fileId"]: i for i in r.json()["items"]}
    assert set(got) == {a, b} and all(i["expiresInSeconds"] == 3600 and "token=download-token" in i["url"] for i in got.values())
    assert r.json()["missing"] == [ghost]


def test_a_file_that_is_not_uploaded_yet_is_missing_not_linked(client, world, fake):
    admin = tok(client, world, "admin")
    pending = up(client, admin, "product_image", "p.png", "image/png", size=1000).json()["fileId"]
    r = client.get("/api/v1/files/download-urls", params={"ids": pending}, headers=hdr(admin))
    assert r.json()["items"] == [] and r.json()["missing"] == [pending]


def test_row_level_security_still_decides_who_sees_which_file(client, world, fake):
    c1, c2 = tok(client, world, "cust_user1"), tok(client, world, "cust_user2")
    mine = _file(client, fake, c1, "return_evidence", "image/jpeg", "e.jpg")
    assert client.get("/api/v1/files/download-urls", params={"ids": mine}, headers=hdr(c1)).json()["items"][0]["fileId"] == mine
    other = client.get("/api/v1/files/download-urls", params={"ids": mine}, headers=hdr(c2)).json()
    assert other["items"] == [] and other["missing"] == [mine]                      # another customer's evidence is not revealed
    assert client.get("/api/v1/files/download-urls", params={"ids": mine}).status_code == 401


def test_bad_input_is_refused(client, world, fake):
    admin = tok(client, world, "admin")
    assert client.get("/api/v1/files/download-urls", params={"ids": "not-a-uuid"}, headers=hdr(admin)).status_code == 422
    assert client.get("/api/v1/files/download-urls", params={"ids": ","}, headers=hdr(admin)).status_code == 422
    many = ",".join(str(uuid.uuid4()) for _ in range(101))
    assert client.get("/api/v1/files/download-urls", params={"ids": many}, headers=hdr(admin)).status_code == 422
