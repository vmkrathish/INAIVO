"""Signed database identity (ID1/ID2). The backend signs who the request is; the database verifies it with a key the runtime role cannot read.

Format of the single setting `app.ctx` (dot separated, no dot can occur inside a field):
    v1.<kid>.<user id|->.<role|->.<auth 0|1>.<worker 0|1>.<expiry epoch seconds>.<nonce hex>.<hex HMAC-SHA256 of everything before it>
The nonce is claimed in the SAME statement that sets the context (identity_claim(ctx)): the database records it against that transaction's id, so a captured context is
useless in any other transaction or connection, and an unclaimed one is useless too. No extra round trip. The key is never logged, returned or put in an exception message."""
from __future__ import annotations

import hashlib
import hmac
import secrets
import time
import uuid
from dataclasses import dataclass


@dataclass(frozen=True)
class SigningKey:
    kid: int
    key: bytes
    ttl_seconds: int = 20

    def __repr__(self) -> str:  # never show the key
        return f"SigningKey(kid={self.kid})"


def parse_key(hex_key: str, kid: int, ttl_seconds: int) -> SigningKey:
    try:
        raw = bytes.fromhex(hex_key.strip())
    except ValueError as e:
        raise ValueError("IDENTITY_SIGNING_KEY must be hexadecimal") from e
    if len(raw) != 32:
        raise ValueError("IDENTITY_SIGNING_KEY must be 32 bytes (64 hex characters)")
    if not 1 <= kid <= 9999:
        raise ValueError("IDENTITY_KEY_ID must be between 1 and 9999")
    if not 1 <= ttl_seconds <= 120:
        raise ValueError("IDENTITY_TTL_SECONDS must be between 1 and 120")
    return SigningKey(kid=kid, key=raw, ttl_seconds=ttl_seconds)


def issue(k: SigningKey, *, user_id: uuid.UUID | str | None, role: str | None, auth: bool = False, worker: bool = False,
          now: float | None = None, nonce: str | None = None) -> str:
    exp = int((time.time() if now is None else now)) + k.ttl_seconds
    body = ".".join(["v1", str(k.kid), str(user_id) if user_id else "-", role or "-", "1" if auth else "0", "1" if worker else "0", str(exp),
                     nonce or secrets.token_hex(8)])
    return body + "." + hmac.new(k.key, body.encode("utf-8"), hashlib.sha256).hexdigest()
