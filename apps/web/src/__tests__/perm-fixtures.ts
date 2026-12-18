// The permission set the API gives each staff role (mirrors backend/app/security/permissions.py for the permissions the sidebar looks at).
export const PERMS: Record<"ADMIN" | "OFFICE_STAFF" | "SALESMAN", string[]> = {
  ADMIN: ["agency:read", "agency:write", "user:read", "user:create:staff", "user:read:customer", "route:read", "route:manage", "catalogue:read", "product:write", "dashboard:read", "inventory:read", "inventory:write",
    "order:read", "order:create", "order:cancel", "return:read", "closing:read", "invoice:read", "invoice:manage", "dispatch:read", "payment:read", "delivery:read", "settings:read", "user:reset-password", "request:review"],
  OFFICE_STAFF: ["agency:read", "user:read:customer", "route:read", "catalogue:read", "product:write", "dashboard:read", "inventory:read", "inventory:write", "order:read", "order:create", "order:cancel", "return:read", "closing:read",
    "invoice:read", "invoice:manage", "dispatch:read", "payment:read", "delivery:read", "settings:read", "request:review"],
  SALESMAN: ["agency:read", "route:read", "catalogue:read", "stock:mine", "user:read:customer", "order:read", "order:create", "sale:read", "closing:read", "closing:submit", "request:customer:create",
    "invoice:read", "dispatch:read", "payment:read", "delivery:read"],
};
