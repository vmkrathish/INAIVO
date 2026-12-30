from fastapi import APIRouter

from . import admin, agency, auth, capabilities, catalogue, customers, deliveries, dispatches, files, geo, internal, inventory, invoices, line_sales, notifications, orders, payments, queries, requests, routes, settings, shop, users

api_router = APIRouter(prefix="/api/v1")
for r in (auth.router, agency.router, users.router, catalogue.router, admin.router, files.router, inventory.router, invoices.router, line_sales.router, dispatches.router, deliveries.router, geo.router, internal.router, orders.router, requests.router, routes.router, shop.router, capabilities.router, notifications.router, payments.router, settings.router, customers.router, queries.router):
    api_router.include_router(r)

from app.storage.local_files import enabled as _local_images_enabled  # noqa: E402

if _local_images_enabled():  # development only: LOCAL_IMAGE_DIR set and ENV is not production
    from . import dev_files  # noqa: E402

    api_router.include_router(dev_files.router)
