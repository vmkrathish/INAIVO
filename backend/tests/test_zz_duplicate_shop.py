"""One shop, one name, one phone number."""
import uuid

from tests.test_customers_module import API, H


def _body(phone, name):
    return {"fullName": name, "phone": phone, "password": "Temp-Passw0rd!9", "role": "CUSTOMER", "shopName": name, "city": "Salem", "ownerName": "Owner", "address": "1 Lane", "postalCode": "600001"}


def test_a_second_shop_with_the_same_name_or_number_is_refused(client, world):
    admin = H(client, world, "admin")
    name = f"Lakshmi Stores {uuid.uuid4().hex[:6]}"
    first = "7" + str(uuid.uuid4().int)[:9]
    assert client.post(f"{API}/users", headers=admin, json=_body(first, name)).status_code in (200, 201)
    again = client.post(f"{API}/users", headers=admin, json=_body("8" + str(uuid.uuid4().int)[:9], "  " + name.upper().replace(" ", "   ")))
    assert again.status_code == 409 and "shop name already exists" in again.text, again.text
    same_phone = client.post(f"{API}/users", headers=admin, json=_body(first, name + " 2"))
    assert same_phone.status_code == 409, same_phone.text
    other = client.post(f"{API}/users", headers=admin, json=_body("9" + str(uuid.uuid4().int)[:9], name + " 3"))
    assert other.status_code in (200, 201), other.text
    renamed = client.patch(f"{API}/users/{other.json()['id']}", headers=admin, json={"shopName": name.lower()})
    assert renamed.status_code == 409, renamed.text
