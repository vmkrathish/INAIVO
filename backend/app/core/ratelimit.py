"""In-process sliding-window limiter. Per instance only: with more than one API instance,
move this to Redis (the interface stays the same)."""
import ipaddress
import os
import time
from collections import defaultdict, deque
from threading import Lock

from fastapi import Request

from app.core.errors import AppError

_trusted: list = []   # ipaddress networks whose X-Forwarded-For may be believed; empty = never


def parse_networks(csv: str | None) -> list:
    """'10.0.0.0/8, 2001:db8::/32, 192.0.2.7' -> networks. An invalid entry is an error: a typo must not silently disable (or widen) the trust."""
    out = []
    for part in (csv or "").split(","):
        part = part.strip()
        if part:
            out.append(ipaddress.ip_network(part, strict=False))
    return out


def configure(enabled: bool, trusted_proxy_cidrs: str | None = "") -> None:
    """Called once by create_app: wires RATE_LIMIT_ENABLED and TRUSTED_PROXY_CIDRS into the process-wide limiter."""
    global _trusted
    limiter.enabled = bool(enabled)
    _trusted = parse_networks(trusted_proxy_cidrs)


def _is_trusted(addr: str) -> bool:
    try:
        ip = ipaddress.ip_address(addr)
    except ValueError:
        return False
    return any(ip in n for n in _trusted)


def client_ip(request: Request) -> str:
    """The caller's address. X-Forwarded-For is read ONLY when the TCP peer is a configured trusted proxy, and then right to left: the first address that is not itself
    a trusted proxy is the client (entries further left are whatever the client chose to send and are ignored). Otherwise the peer address is used."""
    if os.environ.get("RENDER"):
        # Render serves every request through Cloudflare, which always overwrites CF-Connecting-IP with the real caller. The other forwarded headers start with whatever
        # the caller typed (the web server believes them), so a limit keyed on them could be skipped by sending a different fake address each time.
        edge = request.headers.get("cf-connecting-ip", "").strip()
        try:
            return str(ipaddress.ip_address(edge))
        except ValueError:
            pass
    peer = request.client.host if request.client else None
    if not peer:
        return "unknown"
    if not _trusted or not _is_trusted(peer):
        return peer
    hops = [h.strip() for h in request.headers.get("x-forwarded-for", "").split(",") if h.strip()]
    for hop in reversed(hops):
        try:
            ipaddress.ip_address(hop)
        except ValueError:
            return peer          # a malformed header is not believed at all
        if not _is_trusted(hop):
            return hop
    return peer


class RateLimiter:
    def __init__(self) -> None:
        self.enabled = True
        self._hits: dict[str, deque[float]] = defaultdict(deque)
        self._lock = Lock()
        self._swept = time.monotonic()

    def __len__(self) -> int:
        return len(self._hits)

    def _sweep(self, now: float) -> None:
        """Forgets callers that have been quiet, so memory does not grow with every new address. 900 s is the longest window in use."""
        if now - self._swept < 300:
            return
        self._swept = now
        for key in [k for k, q in self._hits.items() if not q or now - q[-1] > 900]:
            del self._hits[key]

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()

    def check(self, key: str, limit: int, window_s: int) -> None:
        if not self.enabled:
            return
        now = time.monotonic()
        with self._lock:
            self._sweep(now)
            q = self._hits[key]
            while q and now - q[0] > window_s:
                q.popleft()
            if len(q) >= limit:
                retry = max(1, int(window_s - (now - q[0])) + 1)
                raise AppError(429, "RATE_LIMITED", "Too many requests. Please wait and try again.", headers={"Retry-After": str(retry)})
            q.append(now)


limiter = RateLimiter()


def rate_limit(name: str, limit: int, window_s: int = 60):
    def dep(request: Request) -> None:
        limiter.check(f"{name}:{client_ip(request)}", limit, window_s)
    return dep
