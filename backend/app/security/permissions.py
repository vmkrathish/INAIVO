from enum import StrEnum


class Role(StrEnum):
    ADMIN = "ADMIN"
    OFFICE_STAFF = "OFFICE_STAFF"
    SALESMAN = "SALESMAN"
    CUSTOMER = "CUSTOMER"


STAFF = frozenset({Role.ADMIN, Role.OFFICE_STAFF})

ROLE_PERMISSIONS: dict[str, frozenset[str]] = {
    Role.ADMIN: frozenset({"agency:read", "agency:write", "user:read", "user:create:staff", "user:create:customer", "user:update", "user:update:customer",
                           "user:reset-password", "route:read", "route:manage", "catalogue:read", "product:write", "product:approve", "master:write", "master:deactivate", "dashboard:read",
                           "file:upload:agency", "file:upload:product", "file:upload:invoice", "file:upload:announcement",
                           "file:upload:evidence", "file:upload:avatar", "audit:read",
                           "inventory:read", "inventory:write", "inventory:approve", "vehicle:manage",
                           "order:read", "order:manage", "order:create", "order:cancel", "discount:approve", "discount:configure", "return:read", "return:manage", "return:inspect", "closing:read", "closing:review", "sale:read",
                           "request:review", "user:read:customer", "invoice:read", "invoice:manage", "invoice:cancel", "invoice:share",
                           "dispatch:read", "dispatch:manage", "dispatch:cancel",
                           "payment:read", "payment:verify", "payment:reversal:request", "payment:reverse",
                           "delivery:read", "delivery:record", "delivery:review", "settings:read", "settings:write", "query:read", "query:manage"}),
    Role.OFFICE_STAFF: frozenset({"agency:read", "user:read:customer", "user:create:customer", "user:update:customer", "route:read", "catalogue:read", "product:write", "master:write",
                                  "dashboard:read", "file:upload:product", "file:upload:invoice", "file:upload:announcement", "file:upload:evidence", "file:upload:avatar",
                                  "inventory:read", "inventory:write",
                                  "order:read", "order:manage", "order:create", "order:cancel", "return:read", "return:manage", "return:inspect", "closing:read", "closing:review", "sale:read",
                                  "request:review", "invoice:read", "invoice:manage", "invoice:share", "dispatch:read", "dispatch:manage",
                                  "payment:read", "payment:verify", "payment:reversal:request",
                                  "delivery:read", "delivery:record", "delivery:review", "settings:read", "query:read", "query:manage"}),
    # A salesman never creates users, products or prices. His normal Create Bill SUBMITS AN ORDER (order:create). Recording a direct route sale from his OWN vehicle ("sale:direct": priced from approved prices
    # only, stock leaves his vehicle once, through sale_post) is a separate permission that no role holds unless the owner switches it on (see permissions_for) and raises customer / location requests that the office reviews. He sees only his own vehicle's stock. "catalogue:read" gives him the price-free product master.
    Role.SALESMAN: frozenset({"return:inspect", "agency:read", "route:read", "catalogue:read", "file:upload:evidence", "file:upload:avatar", "stock:mine", "user:read:customer",
                         "order:read", "order:create", "sale:read", "sale:view", "closing:read", "closing:submit",
                         "sale:line", "request:customer:create", "invoice:read", "invoice:share", "dispatch:read",
                         "payment:read", "payment:collect", "delivery:read", "delivery:record"}),
    Role.CUSTOMER: frozenset({"agency:read", "catalogue:read", "file:upload:evidence", "file:upload:avatar",
                              "order:read", "order:place", "order:cancel", "return:read", "return:request", "invoice:read", "invoice:share", "payment:read", "query:read", "query:raise"}),
}


DIRECT_SALE = "sale:direct"      # Direct Route Sales (sale_post): held by NO role unless the owner switches `direct_route_sales_enabled` on; then salesmen only.


def permissions_for(role) -> frozenset[str]:
    """The permissions of a role at this moment: the fixed table above plus the one switchable permission."""
    from app.core.config import get_settings
    perms = ROLE_PERMISSIONS[Role(role)]
    if Role(role) is Role.SALESMAN and get_settings().direct_route_sales_enabled:
        perms = perms | {DIRECT_SALE}
    return frozenset(perms)
