from fastapi import APIRouter

from . import admin, agency, auth, capabilities, catalogue, files, inventory, orders, requests, routes, users

api_router = APIRouter(prefix="/api/v1")
for r in (auth.router, agency.router, users.router, catalogue.router, admin.router, files.router, inventory.router, orders.router, requests.router, routes.router, capabilities.router):
    api_router.include_router(r)
