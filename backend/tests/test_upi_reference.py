"""UPI / transaction reference: the API trims the same whitespace the React and Flutter clients trim, then applies the one shared rule
(^[A-Za-z0-9][A-Za-z0-9._@/-]{5,39}$), which PostgreSQL's payment_reference_ok() also implements."""
import pytest
from pydantic import ValidationError

from app.schemas.invoices import InvoicePaymentIn
from app.schemas.payments import CollectionIn, ReferenceIn, normalize_reference
from tests.conftest import osql

VALID = ["123456789012", "ab@okbank", "A1.b_c-d/e@x", "x" * 40, "a" * 6]
# (raw, what the clients/API reduce it to)
PADDED = [(" 123456789012 ", "123456789012"), ("\t123456789012\n", "123456789012"), (" 123456789012　", "123456789012"),
          ("﻿123456789012", "123456789012"), ("\r\n 123456789012  ", "123456789012"), ("12345 6789", "12345 6789")]   # inner space is kept (and then rejected by the rule)
INVALID = ["", "short", "12345", "x" * 41, "has space inside", "-leading", ".leading", "bad#char1", "bad$char1", "१२३४५६"]


def db_ok(ref: str) -> bool:
    return osql("select payment_reference_ok('UPI', :r)", r=ref)[0][0]


@pytest.mark.parametrize("raw,clean", PADDED)
def test_normalize_trims_only_edges(raw, clean):
    assert normalize_reference(raw) == clean


def test_normalize_empty_and_none():
    assert normalize_reference(None) is None and normalize_reference("") is None and normalize_reference(" \t\n ") is None


@pytest.mark.parametrize("raw,clean", PADDED[:5])
def test_schemas_store_the_trimmed_value(raw, clean):
    assert InvoicePaymentIn.model_validate({"amount": 10, "method": "UPI", "reference": raw}).reference == clean
    assert ReferenceIn.model_validate({"reference": raw}).reference == clean
    assert CollectionIn.model_validate({"amount": 10, "method": "UPI", "reference": raw}).reference == clean


def test_update_reference_requires_a_value():
    for empty in ("", "   ", "\t\n", " "):
        with pytest.raises(ValidationError):
            ReferenceIn.model_validate({"reference": empty})


@pytest.mark.parametrize("ref", VALID)
def test_database_accepts_the_valid_vectors(ref):
    assert db_ok(ref) is True


@pytest.mark.parametrize("ref", [r for r in INVALID if r])
def test_database_rejects_the_invalid_vectors(ref):
    assert db_ok(ref) is False


@pytest.mark.parametrize("raw,clean", PADDED[:5])
def test_a_padded_valid_reference_passes_the_database_rule_once_trimmed(raw, clean):
    assert db_ok(normalize_reference(raw)) is True
