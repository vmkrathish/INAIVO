from enum import StrEnum


class Role(StrEnum):
    ADMIN = "ADMIN"
    OFFICE_STAFF = "OFFICE_STAFF"
    SALESMAN = "SALESMAN"
    CUSTOMER = "CUSTOMER"


STAFF = frozenset({Role.ADMIN, Role.OFFICE_STAFF})

ROLE_PERMISSIONS: dict[str, frozenset[str]] = {
    Role.ADMIN: frozenset({"agency:read", "agency:write", "user:read", "user:create:staff", "user:create:customer", "user:update", "user:update:customer",
                           "user:reset-password", "route:read", "catalogue:read", "product:write", "product:approve", "master:write", "dashboard:read",
                           "file:upload:agency", "file:upload:product", "file:upload:invoice", "file:upload:announcement",
                           "file:upload:evidence", "file:upload:avatar", "audit:read",
                           "inventory:read", "inventory:write", "inventory:approve", "vehicle:manage"}),
    Role.OFFICE_STAFF: frozenset({"agency:read", "user:read", "user:create:customer", "user:update:customer", "route:read", "catalogue:read", "product:write", "master:write",
                                  "dashboard:read", "file:upload:product", "file:upload:invoice", "file:upload:announcement", "file:upload:evidence", "file:upload:avatar",
                                  "inventory:read", "inventory:write"}),
    Role.SALESMAN: frozenset({"agency:read", "route:read", "catalogue:read", "file:upload:evidence", "file:upload:avatar", "stock:mine"}),
    Role.CUSTOMER: frozenset({"agency:read", "catalogue:read", "file:upload:evidence", "file:upload:avatar"}),
}
