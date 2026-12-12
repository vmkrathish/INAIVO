"""The web client is written against packages/contracts (Zod). The FastAPI responses must carry every field those contracts declare."""
import re
import uuid
from pathlib import Path

from tests.conftest import hdr, login, osql
from tests.test_api_access import PROFILE

CONTRACTS = Path(__file__).resolve().parents[2] / "packages" / "contracts" / "src"


def zod_keys(file: str, name: str) -> set[str]:
    src = (CONTRACTS / file).read_text(encoding="utf-8")
    block = src.split(f"export const {name} = z.object({{", 1)[1].split("});", 1)[0]
    return set(re.findall(r"\b(\w+):\s*(?:z\.|[A-Z]\w*)", block))


def test_login_response_matches_the_contract(client, world):
    body = login(client, world.users["admin"])
    assert zod_keys("auth.ts", "LoginResponse") <= set(body) and zod_keys("auth.ts", "UserOut") <= set(body["user"])
    assert set(body["user"]) == zod_keys("auth.ts", "UserOut")


def test_agency_profile_matches_the_contract(client, world):
    tok = login(client, world.users["admin"])["accessToken"]
    r = client.put("/api/v1/agency/profile", headers=hdr(tok), json=PROFILE).json()
    assert zod_keys("agency.ts", "AgencyProfileIn") <= set(r) and {"logoFileId", "updatedAt"} <= set(r)


def test_catalogue_matches_the_contract_and_money_is_a_string(client, world):
    tok = login(client, world.users["cust_user1"])["accessToken"]
    code = osql("select product_code from products where id = :p", p=world.product)[0][0]   # look the product up by its own code: the list is paged and every test product has the same name
    items = client.get("/api/v1/products", headers=hdr(tok), params={"search": code}).json()
    mine = next(i for i in items if i["id"] == str(world.product))
    assert zod_keys("catalogue.ts", "Product") == set(mine)  # same fields, both ways
    admin_tok = login(client, world.users["admin"])["accessToken"]
    admin_item = next(i for i in client.get("/api/v1/products", headers=hdr(admin_tok), params={"status": "ALL", "search": code}).json() if i["id"] == str(world.product))
    assert set(admin_item) == zod_keys("catalogue.ts", "Product")
    assert zod_keys("catalogue.ts", "Packaging") == set(mine["packaging"])
    assert isinstance(mine["retailerCasePrice"], str) and isinstance(mine["taxRate"], str)
    units = client.get(f"/api/v1/products/{world.product}/order-units", headers=hdr(tok)).json()
    assert zod_keys("catalogue.ts", "OrderUnit") == set(units[0]) and all(isinstance(u["amount"], str) for u in units)


def test_file_responses_match_the_contract(client, world):
    from app.main import app
    from app.storage.supabase import get_storage
    from tests.fake_storage import Fake

    f = Fake()
    app.dependency_overrides[get_storage] = lambda: f.storage
    try:
        tok = login(client, world.users["admin"])["accessToken"]
        up = client.post("/api/v1/files/upload-url", headers=hdr(tok), json={"purpose": "agency_logo", "filename": "l.png", "mimeType": "image/png", "sizeBytes": 10}).json()
        assert zod_keys("files.ts", "UploadUrlResponse") <= set(up)
        f.objects[f"{up['bucket']}/{up['path']}"] = {"size": 10, "content_type": "image/png"}
        f.data[f"{up['bucket']}/{up['path']}"] = b"\x89PNG\r\n\x1a\n" + b"\0" * 8
        conf = client.post(f"/api/v1/files/{up['fileId']}/confirm", headers=hdr(tok)).json()
        assert zod_keys("files.ts", "FileOut") <= set(conf)
        dl = client.get(f"/api/v1/files/{up['fileId']}/download-url", headers=hdr(tok)).json()
        assert zod_keys("files.ts", "DownloadUrlResponse") <= set(dl)
    finally:
        app.dependency_overrides.pop(get_storage, None)


def test_openapi_describes_the_api(client):
    spec = client.get("/api/openapi.json").json()
    for p in ("/api/v1/auth/login", "/api/v1/auth/refresh", "/api/v1/agency/profile", "/api/v1/products", "/api/v1/users", "/api/v1/files/upload-url", "/api/v1/health/ready"):
        assert p in spec["paths"], p
    assert "bearer" in str(spec["components"]["securitySchemes"]).lower()
    assert not [p for p in spec["paths"] if "tenant" in p or "platform" in p or "register" in p]
