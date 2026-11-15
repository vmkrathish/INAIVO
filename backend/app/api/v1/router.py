from fastapi import APIRouter

from . import admin, agency, auth, capabilities, catalogue, files, inventory, routes, users

api_router = APIRouter(prefix="/api/v1")
for r in (auth.router, agency.router, users.router, catalogue.router, admin.router, files.router, inventory.router, routes.router, capabilities.router):
    api_router.include_router(r)
