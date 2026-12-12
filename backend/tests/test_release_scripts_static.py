"""Static regression checks for two Phase 10.1 findings (they read files only: no database is touched).

1. scripts/backup_restore_verify.sh must never pass the source credential on a command line (visible to every local user in `ps`).
2. 0044's rollback must give the runtime role back the INSERT/UPDATE/DELETE the 0044 up revoked (the 0041 schema had them)."""
import re
import pytest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_backup_script_never_puts_the_source_url_on_a_command_line():
    text = (ROOT / "scripts" / "backup_restore_verify.sh").read_text(encoding="utf-8")
    code = "\n".join(l for l in text.splitlines() if not l.lstrip().startswith("#"))
    for cmd in ("psql", "pg_dump", "pg_restore", "createdb"):
        for line in code.splitlines():
            assert not re.search(rf"\b{cmd}\b[^|;]*\$\{{?SRC\}}?\b", line), f"{cmd} receives the source URL as an argument: {line.strip()}"
    assert "unset SRC" in code, "the connection string must be forgotten once it has been split into environment variables"
    assert re.search(r"unset PGOPTIONS PGHOST PGPORT PGUSER PGPASSWORD", code), "the restore side must start without any source libpq variables"
    assert "PGHOST=localhost" in code, "the restore target must be forced to the local server"


def test_0044_down_restores_the_runtime_roles_write_privileges():
    down = (ROOT / "backend" / "alembic" / "proposed" / "0044_delivery_workflow.down.sql").read_text(encoding="utf-8")
    up = (ROOT / "backend" / "alembic" / "proposed" / "0044_delivery_workflow.up.sql").read_text(encoding="utf-8")
    assert re.search(r"revoke insert, update, delete on deliveries, delivery_items, delivery_reminders from inaivo_app", up)
    assert re.search(r"(?m)^grant insert, update, delete on deliveries, delivery_items, delivery_reminders to inaivo_app;", down)


import json as _json, shutil as _shutil, socket as _socket, subprocess as _subprocess
_REPO = Path(__file__).resolve().parents[2]


def test_storage_key_helper_never_prints_or_passes_the_key_on_a_command_line():
    s = (_REPO / "scripts/set_storage_key.sh").read_text()
    assert "read -rs" in s                                    # typed hidden
    assert "check-ignore" in s                                # refuses a .env that Git would track
    assert "echo \"$KEY\"" not in s and "echo $KEY" not in s and "printf '%s\\n' \"$KEY\"" not in s
    assert "curl" not in s and "http" not in s.replace("https://", "")  # nothing is sent anywhere
    assert "chmod 600" in s and 'KEY=""' in s     # the variable is cleared on exit
    assert "eyJ*|sb_secret_*" in s


def test_flutter_never_holds_the_storage_key():
    files = list((_REPO / "apps/mobile/lib").rglob("*.dart"))
    assert [p.name for p in files if "SERVICE_ROLE" in p.read_text()] == ["catalogue_api.dart"]   # only the console hint that names the setting
    for p in files:
        text = p.read_text()
        assert "fromEnvironment('SUPABASE" not in text and "eyJ" not in text, p


def test_release_defaults_are_the_render_api_and_no_application_default_names_a_local_server():
    dart = (_REPO / "apps/mobile/lib/data/api_client.dart").read_text()
    assert "const _productionApi = 'https://inaivo.onrender.com'" in dart
    chooser = dart.split("String chooseApiBase")[1].split("const kFlutterWebDevOrigin")[0]      # the function that picks the API: no local address in it
    assert "localhost" not in chooser and "10.0.2.2" not in chooser and "127.0.0.1" not in chooser
    assert "10.0.2.2" not in dart and "127.0.0.1" not in dart.split("final apiBase")[0]
    code = "\n".join(l for l in dart.splitlines() if not l.lstrip().startswith("//"))
    assert code.count("localhost") == 1 and "kFlutterWebDevOrigin = 'http://localhost:5180'" in dart   # only the CORS-origin constant used by the developer hint
    assert "startsWith('https://')" in dart                              # a release build ignores any non-https API_BASE
    web = (_REPO / "apps/web/src/lib/api.ts").read_text()
    assert 'PRODUCTION_API = "https://inaivo.onrender.com"' in web and "import.meta.env.PROD" in web
    vite = (_REPO / "apps/web/vite.config.ts").read_text()
    assert '"https://inaivo.onrender.com"' in vite and "localhost:800" not in vite
    cfg = _json.loads((_REPO / ".vscode/launch.json").read_text())
    assert all("800" not in " ".join(c.get("args", [])) + c.get("command", "") for c in cfg["configurations"])
    names = [c["name"] for c in cfg["configurations"]]
    assert all(n in names for comp in cfg["compounds"] for n in comp["configurations"])


def test_no_start_script_for_a_local_backend_remains_in_the_repository():
    for f in ("dev.sh", "start_local.sh", "scripts/run_deployed_backend.sh", "scripts/dev_backend.sh", "scripts/local_up.sh", "apps/mobile/tool/serve_web.mjs"):
        assert not (_REPO / f).exists(), f
