"""In-process sliding-window limiter. Per instance only: with more than one API instance,
move this to Redis (the interface stays the same)."""
import time
from collections import defaultdict, deque
from threading import Lock

from fastapi import Request

from app.core.errors import AppError


class RateLimiter:
    def __init__(self) -> None:
        self.enabled = True
        self._hits: dict[str, deque[float]] = defaultdict(deque)
        self._lock = Lock()

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()

    def check(self, key: str, limit: int, window_s: int) -> None:
        if not self.enabled:
            return
        now = time.monotonic()
        with self._lock:
            q = self._hits[key]
            while q and now - q[0] > window_s:
                q.popleft()
            if len(q) >= limit:
                raise AppError(429, "RATE_LIMITED", "Too many requests. Please wait and try again.")
            q.append(now)


limiter = RateLimiter()


def rate_limit(name: str, limit: int, window_s: int = 60):
    def dep(request: Request) -> None:
        ip = request.client.host if request.client else "unknown"
        limiter.check(f"{name}:{ip}", limit, window_s)
    return dep
