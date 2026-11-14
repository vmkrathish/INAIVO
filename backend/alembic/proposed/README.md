# Proposed migrations (not applied, not part of `alembic upgrade head`)

`0007_function_search_path` is prepared, tested locally and **waiting for the owner's approval** before it is applied to Supabase.
It lives here, outside `alembic/versions/`, so that `alembic current` and `alembic upgrade head` on the live project stay at `0006`.

To apply it after approval: copy `0007_function_search_path.{up,down}.sql` to `alembic/sql/`, add `alembic/versions/0007_function_search_path.py`
(same shape as `0006_admin_features.py`, `down_revision = "0006"`), then `alembic upgrade head`.

Local test run with it applied: `INAIVO_TEST_PROPOSED=1 pytest`.
