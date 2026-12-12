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
                           "order:read", "order:manage", "return:read", "return:manage", "closing:read", "closing:review", "sale:read",
                           "request:review", "request:customer:approve", "request:customer:create", "user:read:customer", "invoice:read", "invoice:manage", "invoice:cancel", "invoice:share",
                           "dispatch:read", "dispatch:manage", "dispatch:cancel",
                           "payment:read", "payment:verify", "payment:reversal:request", "payment:reverse",
                           "delivery:read", "delivery:record", "delivery:review", "settings:read", "settings:write"}),
    Role.OFFICE_STAFF: frozenset({"agency:read", "user:read:customer", "user:create:customer", "user:update:customer", "route:read", "catalogue:read", "product:write", "master:write",
                                  "dashboard:read", "file:upload:product", "file:upload:invoice", "file:upload:announcement", "file:upload:evidence", "file:upload:avatar",
                                  "inventory:read", "inventory:write",
                                  "order:read", "order:manage", "return:read", "return:manage", "closing:read", "closing:review", "sale:read",
                                  "request:review", "request:customer:create", "request:bill:create", "invoice:read", "invoice:manage", "invoice:share", "dispatch:read", "dispatch:manage",
                                  "payment:read", "payment:verify", "payment:reversal:request",
                                  "delivery:read", "delivery:record", "delivery:review", "settings:read"}),
    # A salesman never creates users, products or prices and never posts a sale by himself: he raises requests (customer, location, bill) that the office
    # reviews, and sees only his own vehicle's stock. "catalogue:read" gives him the price-free product master.
    Role.SALESMAN: frozenset({"agency:read", "route:read", "catalogue:read", "file:upload:evidence", "file:upload:avatar", "stock:mine", "user:read:customer",
                         "order:read", "sale:read", "closing:read", "closing:submit",
                         "request:customer:create", "request:bill:create", "invoice:read", "invoice:share", "dispatch:read",
                         "payment:read", "payment:collect", "delivery:read", "delivery:record"}),
    Role.CUSTOMER: frozenset({"agency:read", "catalogue:read", "file:upload:evidence", "file:upload:avatar",
                              "order:read", "order:place", "return:read", "return:request", "invoice:read", "invoice:share", "payment:read"}),
}
