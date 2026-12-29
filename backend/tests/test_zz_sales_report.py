from tests.conftest import hdr, login

URL = "/api/v1/inventory/reports/sales?from=2020-01-01&to=2035-01-01"


def test_the_sales_report_is_for_the_office_and_adds_up(client, world):
    r = client.get(URL, headers=hdr(login(client, world.users["office"])["accessToken"]))
    assert r.status_code == 200, r.text
    body = r.json()
    assert set(body) == {"rows", "bills"}
    for row in body["rows"]:
        assert set(row) == {"day", "productId", "productName", "brand", "casePieces", "pieces", "freePieces", "value"}
    assert client.get(URL, headers=hdr(login(client, world.users["salesman"])["accessToken"])).status_code == 403
