"""Refuses oversized request bodies before they are read into memory, whether or not the caller says how big they are."""
from starlette.responses import JSONResponse

from app.core.context import request_id_var


class _TooLarge(Exception):
    pass


def _refusal() -> JSONResponse:
    return JSONResponse({"code": "REQUEST_TOO_LARGE", "message": "That request is too large.", "requestId": request_id_var.get()}, status_code=413)


class BodyLimit:
    def __init__(self, app, max_bytes: int) -> None:
        self.app, self.max_bytes = app, max_bytes

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        declared = dict(scope["headers"]).get(b"content-length", b"")
        if declared.isdigit() and int(declared) > self.max_bytes:
            return await _refusal()(scope, receive, send)
        seen = 0

        async def counted():
            nonlocal seen
            message = await receive()
            if message["type"] == "http.request":
                seen += len(message.get("body", b""))
                if seen > self.max_bytes:
                    raise _TooLarge()
            return message

        try:
            await self.app(scope, counted, send)
        except _TooLarge:
            await _refusal()(scope, receive, send)
