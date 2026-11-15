"""One set of input rules shared by every form the server accepts (the web and mobile apps apply the same rules before sending, but the server
never relies on that). Each helper trims first, so a value made of spaces counts as empty."""
import re

GSTIN_RE = re.compile(r"^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$")
PHONE_MESSAGE = "Enter a 10-digit mobile number (digits only)"
PIN_MESSAGE = "Enter a 6-digit PIN code"
GSTIN_MESSAGE = "Enter a valid 15-character GSTIN"
_PHONE = re.compile(r"^[0-9]{10}$")
_PIN = re.compile(r"^[0-9]{6}$")


def trimmed(v):
    """Strip surrounding whitespace from a string; anything else is returned unchanged."""
    return v.strip() if isinstance(v, str) else v


def blank_to_none(v):
    """Optional text: whitespace-only counts as not supplied."""
    v = trimmed(v)
    return None if v == "" else v


def required_text(v, label: str = "This field"):
    v = trimmed(v)
    if not isinstance(v, str) or v == "":
        raise ValueError(f"{label} is required")
    return v


def phone10(v):
    """Exactly ten digits: fewer or more is rejected. (+91 or spaces are not accepted: the app stores the plain number.)"""
    v = trimmed(v)
    if not isinstance(v, str) or not _PHONE.fullmatch(v):
        raise ValueError(PHONE_MESSAGE)
    return v


def optional_phone10(v):
    v = blank_to_none(v)
    return None if v is None else phone10(v)


def pin6(v):
    v = trimmed(v)
    if not isinstance(v, str) or not _PIN.fullmatch(v):
        raise ValueError(PIN_MESSAGE)
    return v


def optional_pin6(v):
    v = blank_to_none(v)
    return None if v is None else pin6(v)


def optional_gstin(v):
    """Upper-cased and checked against the GSTIN format when supplied; blank means not supplied (never guessed)."""
    v = blank_to_none(v)
    if v is None:
        return None
    v = v.upper()
    if not GSTIN_RE.fullmatch(v):
        raise ValueError(GSTIN_MESSAGE)
    return v
