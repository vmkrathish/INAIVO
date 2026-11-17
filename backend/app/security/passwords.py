from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError

# The one password-length policy for the whole backend (API schemas and the command line). Length is the only complexity rule on purpose.
MIN_PASSWORD_LENGTH = 6
MAX_PASSWORD_LENGTH = 128
# The initial / reset password for every new or reset account (agreed business rule). It is only ever a temporary, must-change value: the account is flagged
# must_change_password, every other endpoint refuses until it is replaced, and it can never be chosen again as a real password.
DEFAULT_TEMPORARY_PASSWORD = "srs2026"
PASSWORD_MIN_MESSAGE = f"Password must contain at least {MIN_PASSWORD_LENGTH} characters."

_ph = PasswordHasher()  # Argon2id with library defaults (RFC 9106 low-memory profile)
DUMMY_HASH = _ph.hash("timing-equaliser-not-a-real-password")


def hash_password(password: str) -> str:
    return _ph.hash(password)


def verify_password(hashed: str, password: str) -> bool:
    try:
        return _ph.verify(hashed, password)
    except (VerifyMismatchError, VerificationError, InvalidHashError):
        return False


def needs_rehash(hashed: str) -> bool:
    return _ph.check_needs_rehash(hashed)
