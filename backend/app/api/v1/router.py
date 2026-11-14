from fastapi import APIRouter

from . import admin, agency, auth, catalogue, files, users

api_router = APIRouter(prefix="/api/v1")
for r in (auth.router, agency.router, users.router, catalogue.router, admin.router, files.router):
    api_router.include_router(r)
