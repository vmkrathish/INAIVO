from fastapi import HTTPException


class AppError(HTTPException):
    """Error with a stable machine code. Messages never contain secrets or internals."""

    def __init__(self, status: int, code: str, message: str, headers: dict[str, str] | None = None):
        super().__init__(status_code=status, detail={"code": code, "message": message}, headers=headers)


def unauthorized(msg: str = "Authentication required") -> AppError:
    return AppError(401, "UNAUTHORIZED", msg)


def forbidden(msg: str = "You do not have permission to do this") -> AppError:
    return AppError(403, "FORBIDDEN", msg)


def not_found(what: str = "Resource") -> AppError:
    return AppError(404, "NOT_FOUND", f"{what} not found")


def conflict(code: str, msg: str) -> AppError:
    return AppError(409, code, msg)


def bad_request(code: str, msg: str) -> AppError:
    return AppError(400, code, msg)
