import pytest

from tests.conftest import assert_disposable_database


def test_the_suite_refuses_supabase_and_any_remote_database():
    assert_disposable_database("postgresql+psycopg://inaivo_app:x@localhost:5432/inaivo_test", "postgresql+psycopg://o:x@127.0.0.1:5432/inaivo_test")
    for bad in ("postgresql://postgres:x@db.abcdefghijkl.supabase.co:5432/postgres", "postgresql://u:x@aws-0-ap-south-1.pooler.supabase.com:6543/postgres",
                "postgresql://u:x@prod-db.example.com:5432/inaivo", "postgresql://u:x@localhost:5432/x?host=db.supabase.co"):
        with pytest.raises(RuntimeError, match="never Supabase or production"):
            assert_disposable_database(bad)
