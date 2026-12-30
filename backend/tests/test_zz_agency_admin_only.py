"""Agency Profile editing is the administrator's alone, enforced by the API (the apps also hide the entry). Everyone still reads the identity card: name, logo, payment details."""
import uuid

from tests.test_api_access import PROFILE
from tests.test_phase2 import H

API = "/api/v1"
CONFIG_KEYS = {"invoicePrefix", "invoiceFooter", "taxEnabled", "invoiceTerms", "defaultDiscountPolicy"}


def test_only_the_administrator_can_change_the_agency_profile_or_logo(client, world):
    for who in ("office", "salesman", "cust_user1"):
        h = H(client, world, who)
        assert client.put(f"{API}/agency/profile", headers=h, json={**PROFILE, "ownerName": "Hacker"}).status_code == 403, who
        assert client.put(f"{API}/agency/logo", headers=h, json={"fileId": str(uuid.uuid4())}).status_code == 403, who
    assert client.put(f"{API}/agency/profile", json=PROFILE).status_code == 401
    ok = client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json={**PROFILE, "ownerName": "M Kumar"})
    assert ok.status_code == 200 and ok.json()["ownerName"] == "M Kumar"


def test_everyone_can_still_read_the_agency_identity_but_only_the_administrator_gets_the_editable_profile(client, world):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    admin = client.get(f"{API}/agency/profile", headers=H(client, world, "admin")).json()
    assert admin["displayName"]
    for who in ("office", "salesman", "cust_user1"):
        r = client.get(f"{API}/agency/profile", headers=H(client, world, who))
        assert r.status_code == 200 and r.json()["displayName"] == admin["displayName"], who          # the name shown in every header stays visible
        assert not (CONFIG_KEYS & set(r.json())), (who, CONFIG_KEYS & set(r.json()))                    # no invoice / tax configuration leaves the server


def test_every_role_gets_the_agency_contact_details_shown_on_the_agency_card(client, world):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    admin = client.get(f"{API}/agency/profile", headers=H(client, world, "admin")).json()
    seller = client.get(f"{API}/agency/profile", headers=H(client, world, "salesman")).json()
    assert seller["phone"] == admin["phone"] and seller["addressLine1"] == admin["addressLine1"]
    shop = client.get(f"{API}/agency/profile", headers=H(client, world, "cust_user1")).json()
    assert shop["phone"] == admin["phone"] and shop["addressBlock"] and shop["gstin"] == admin["gstin"] and "bankAccountNumber" in shop
