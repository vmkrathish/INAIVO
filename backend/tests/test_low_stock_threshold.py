"""Low-stock warning: ONE effective threshold per product (its own level, else the global default in CASES), used by the stock list, the summary and the dashboard.
The default is 5-20 cases; a product's own level overrides it for that product only and clearing it restores the default. Quantities are compared as TOTAL pieces against
cases x the product's case size, so loose pieces are never compared with a case count."""
import pytest

from tests.conftest import osql
from tests.test_inventory import API, H, stocked  # noqa: F401
from tests.test_settings import by_key, put  # noqa: F401
from tests.test_settings import clean as _clean  # noqa: F401  (autouse: removes the setting before and after)

INV = "/api/v1/inventory"
PER_CASE = 9   # the test world's product


@pytest.fixture(autouse=True)
def _reset_setting():
    osql("delete from app_settings where setting_key = 'inventory.low_stock_cases'")
    yield
    osql("delete from app_settings where setting_key = 'inventory.low_stock_cases'")


def row(client, world):
    code = osql("select product_code from products where id = :p", p=world.product)[0][0]
    return next(x for x in client.get(f"{INV}/stock", params={"search": code}, headers=H(client, world, "admin")).json()["items"] if x["productId"] == str(world.product))


def set_default(client, world, cases):
    r = put(client, world, "admin", {"inventory.low_stock_cases": cases})
    assert r.status_code == 200, r.text


def own_level(client, world, **body):
    r = client.put(f"{INV}/products/{world.product}/low-stock", headers=H(client, world, "admin"), json=body)
    assert r.status_code == 204, r.text


def low_count(client, world):
    return client.get("/api/v1/dashboard", headers=H(client, world, "admin")).json()["stock"]["lowStockCount"]


@pytest.mark.parametrize("bad", [0, 4, 21, 100, -5, 7.5, "10", True, None])
def test_the_global_default_accepts_only_5_to_20_whole_cases(client, world, bad):
    assert put(client, world, "admin", {"inventory.low_stock_cases": bad}).status_code in (400, 422)
    assert by_key(client.get("/api/v1/settings", headers=H(client, world, "admin")).json())["inventory.low_stock_cases"]["value"] == 10   # nothing was saved


@pytest.mark.parametrize("ok", [5, 12, 20])
def test_the_edges_and_the_middle_of_the_range_are_saved(client, world, ok):
    set_default(client, world, ok)
    item = by_key(client.get("/api/v1/settings", headers=H(client, world, "admin")).json())["inventory.low_stock_cases"]
    assert item["value"] == ok and item["min"] == 5 and item["max"] == 20 and "default" in item["help"].lower()


def test_only_an_administrator_can_change_the_default(client, world):
    assert put(client, world, "office", {"inventory.low_stock_cases": 8}).status_code == 403
    assert put(client, world, "salesman", {"inventory.low_stock_cases": 8}).status_code == 403


def test_the_default_applies_to_products_without_their_own_level(client, world):
    stocked(client, world, PER_CASE * 12)                       # 12 cases
    r = row(client, world)
    assert r["status"] == "IN_STOCK" and r["lowStockCustom"] is False and r["lowStockAt"] == 10 * PER_CASE   # default 10 cases
    set_default(client, world, 15)
    r = row(client, world)
    assert r["status"] == "LOW" and r["lowStockAt"] == 15 * PER_CASE and r["lowStockCustom"] is False        # follows the new default at once
    set_default(client, world, 5)
    assert row(client, world)["status"] == "IN_STOCK"
    assert client.get(f"{INV}/stock", headers=H(client, world, "admin")).json()["summary"]["lowStockDefaultCases"] == 5


def test_a_product_level_overrides_only_that_product_and_clearing_it_restores_the_default(client, world):
    stocked(client, world, PER_CASE * 12)
    set_default(client, world, 15)
    assert row(client, world)["status"] == "LOW"
    own_level(client, world, cases=3, loose=0)                    # this product alone: warn at 3 cases
    r = row(client, world)
    assert r["lowStockCustom"] is True and r["lowStockAt"] == 3 * PER_CASE and r["status"] == "IN_STOCK"
    for g in (20, 5, 12):                                         # changing the global default never touches the product's own level
        set_default(client, world, g)
        r = row(client, world)
        assert r["lowStockCustom"] is True and r["lowStockAt"] == 3 * PER_CASE and r["status"] == "IN_STOCK"
    assert osql("select low_stock_pieces from products where id = :p", p=world.product)[0][0] == 3 * PER_CASE
    own_level(client, world)                                      # cleared: it inherits the default again
    r = row(client, world)
    assert r["lowStockCustom"] is False and r["lowStockAt"] == 12 * PER_CASE and r["status"] == "LOW" and osql("select low_stock_pieces from products where id = :p", p=world.product)[0][0] is None
    set_default(client, world, 20)
    assert row(client, world)["lowStockAt"] == 20 * PER_CASE      # ...and keeps following it


def test_the_changing_global_default_does_not_rewrite_any_product(client, world):
    own_level(client, world, cases=2, loose=0)
    before = osql("select count(*) from products where low_stock_pieces is not null")[0][0]
    set_default(client, world, 7)
    set_default(client, world, 19)
    assert osql("select count(*) from products where low_stock_pieces is not null")[0][0] == before   # the default is ONE setting; no product row is written


@pytest.mark.parametrize("pieces,status", [(PER_CASE * 5 - 1, "LOW"), (PER_CASE * 5, "LOW"), (PER_CASE * 5 + 1, "IN_STOCK")])
def test_the_warning_compares_total_pieces_with_cases_times_case_size_never_loose_pieces(client, world, pieces, status):
    stocked(client, world, pieces)
    set_default(client, world, 5)                                 # 5 cases = 45 pieces: 4 cases + 8 loose is still low, 5 cases + 1 loose is not
    r = row(client, world)
    assert r["status"] == status and r["lowStockAt"] == 5 * PER_CASE
    assert (r["cases"], r["loosePieces"]) == divmod(pieces, PER_CASE)   # the case/piece split shown is unchanged


def test_the_dashboard_uses_the_same_effective_threshold(client, world):
    stocked(client, world, PER_CASE * 12)
    set_default(client, world, 10)
    d = client.get("/api/v1/dashboard", headers=H(client, world, "admin")).json()["stock"]
    assert d["lowStockThresholdCases"] == 10
    at10 = d["lowStockCount"]                                     # (the shared test database also holds products from earlier runs: compare counts, not absolutes)
    set_default(client, world, 15)                                # 12 cases is now low
    at15 = low_count(client, world)
    assert at15 >= at10 + 1
    own_level(client, world, cases=3, loose=0)                    # its own level wins: this product is not low any more
    after = client.get("/api/v1/dashboard", headers=H(client, world, "admin")).json()["stock"]
    assert after["lowStockCount"] == at15 - 1 and after["lowStockThresholdCases"] == 15
    own_level(client, world)                                      # cleared: it follows the default again
    assert low_count(client, world) == at15


def test_the_summary_low_count_matches_the_rows(client, world):
    stocked(client, world, PER_CASE * 12)
    set_default(client, world, 20)
    code = osql("select product_code from products where id = :p", p=world.product)[0][0]
    body = client.get(f"{INV}/stock", params={"search": code, "limit": 500}, headers=H(client, world, "admin")).json()   # the shared test database holds many other products
    assert body["summary"]["low"] == sum(1 for x in body["items"] if x["status"] == "LOW")


def test_office_staff_can_set_a_product_level_but_salesmen_and_customers_cannot(client, world):
    path = f"{INV}/products/{world.product}/low-stock"
    assert client.put(path, headers=H(client, world, "office"), json={"cases": 4, "loose": 0}).status_code == 204
    assert client.put(path, headers=H(client, world, "salesman"), json={"cases": 4, "loose": 0}).status_code == 403
    assert client.put(path, headers=H(client, world, "cust_user1"), json={"cases": 4, "loose": 0}).status_code == 403


def test_a_stored_value_outside_the_range_is_ignored_and_the_builtin_default_is_used(client, world):
    osql("alter table app_settings disable trigger trg_app_settings_validate")   # simulates a value saved before the range existed (the database guard would refuse it now)
    try:
        osql("insert into app_settings (setting_key, setting_value) values ('inventory.low_stock_cases', '2'::jsonb) on conflict (setting_key) do update set setting_value = excluded.setting_value")
    finally:
        osql("alter table app_settings enable trigger trg_app_settings_validate")
    stocked(client, world, PER_CASE * 12)
    assert row(client, world)["lowStockAt"] == 10 * PER_CASE
    assert client.get("/api/v1/dashboard", headers=H(client, world, "admin")).json()["stock"]["lowStockThresholdCases"] == 10


# ---- case-to-piece conversion across case sizes, and overrides surviving global changes ---------------------------------------------------------------------------

def row_of(client, world, product):
    code = osql("select product_code from products where id = :p", p=product)[0][0]
    return next(x for x in client.get(f"{INV}/stock", params={"search": code, "limit": 500}, headers=H(client, world, "admin")).json()["items"] if x["productId"] == str(product))


def own_level_of(client, world, product, **body):
    r = client.put(f"{INV}/products/{product}/low-stock", headers=H(client, world, "admin"), json=body)
    assert r.status_code == 204, r.text


def stored_override(product):
    return osql("select low_stock_pieces from products where id = :p", p=product)[0][0]


@pytest.mark.parametrize("per_case", [1, 6, 12, 24])
@pytest.mark.parametrize("cases", [5, 10, 20])
def test_the_global_case_default_is_converted_with_each_products_own_case_size(client, world, per_case, cases):
    p = world.new_product(per_case=per_case)
    world.stock(p, per_case * 30)
    set_default(client, world, cases)
    r = row_of(client, world, p)
    assert r["lowStockAt"] == cases * per_case and r["lowStockCustom"] is False and r["piecesPerCase"] == per_case


@pytest.mark.parametrize("per_case", [6, 24])
def test_stock_is_compared_as_total_pieces_so_loose_pieces_never_count_as_cases(client, world, per_case):
    set_default(client, world, 5)                                        # 5 cases = 5 x per_case pieces
    limit = 5 * per_case
    for pieces, low in [(limit - 1, True), (limit, True), (limit + 1, False), (4 * per_case + (per_case - 1), True), (5 * per_case + 1, False)]:
        p = world.new_product(per_case=per_case)                         # a fresh product for each stock level
        world.stock(p, pieces)
        r = row_of(client, world, p)
        assert (r["status"] == "LOW") is low, (pieces, r["status"])      # 4 cases + (per_case-1) loose pieces is still below 5 cases


def test_a_custom_level_is_stored_from_cases_in_that_products_pieces_and_labelled_custom(client, world):
    p = world.new_product(per_case=24)
    world.stock(p, 24 * 30)
    own_level_of(client, world, p, cases=3, loose=0)
    r = row_of(client, world, p)
    assert r["lowStockAt"] == 72 and r["lowStockCustom"] is True and stored_override(p) == 72


def test_changing_the_global_default_never_overwrites_or_ignores_a_custom_level(client, world):
    custom, inherited = world.new_product(per_case=12), world.new_product(per_case=12)
    world.stock(custom, 12 * 30); world.stock(inherited, 12 * 30)
    own_level_of(client, world, custom, cases=3, loose=0)
    for g in (5, 20, 7, 10):
        set_default(client, world, g)
        c, i = row_of(client, world, custom), row_of(client, world, inherited)
        assert c["lowStockAt"] == 36 and c["lowStockCustom"] is True and stored_override(custom) == 36          # the override is untouched
        assert i["lowStockAt"] == g * 12 and i["lowStockCustom"] is False and stored_override(inherited) is None   # the inheriting product follows the global
    own_level_of(client, world, custom)                                  # clearing: the product inherits again
    set_default(client, world, 8)
    r = row_of(client, world, custom)
    assert r["lowStockAt"] == 8 * 12 and r["lowStockCustom"] is False and stored_override(custom) is None


def test_one_product_override_does_not_change_another_products_level(client, world):
    a, b = world.new_product(per_case=12), world.new_product(per_case=24)
    world.stock(a, 12 * 30); world.stock(b, 24 * 30)
    own_level_of(client, world, a, cases=6, loose=0)
    assert row_of(client, world, a)["lowStockAt"] == 72
    assert row_of(client, world, b)["lowStockAt"] == 10 * 24 and row_of(client, world, b)["lowStockCustom"] is False
