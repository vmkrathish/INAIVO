from fastapi import APIRouter

from . import admin, agency, auth, capabilities, catalogue, dispatches, files, geo, inventory, invoices, notifications, orders, requests, routes, shop, users

api_router = APIRouter(prefix="/api/v1")
for r in (auth.router, agency.router, users.router, catalogue.router, admin.router, files.router, inventory.router, invoices.router, dispatches.router, geo.router, orders.router, requests.router, routes.router, shop.router, capabilities.router, notifications.router):
    api_router.include_router(r)
