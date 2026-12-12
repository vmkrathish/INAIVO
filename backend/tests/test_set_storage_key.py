"""Behaviour of scripts/set_storage_key.sh, run for real against a throw-away repository with FAKE keys.

No real key, no network, no database. The script is copied into a temporary Git repository so its Git-ignore check, file handling and
permissions can be exercised exactly as they run on a developer machine.
"""
import os
import shutil
import stat
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "set_storage_key.sh"
FAKE = "eyJ" + "FAKEFAKE" * 6
FAKE2 = "sb_secret_" + "OTHERFAKE" * 4

pytestmark = pytest.mark.skipif(shutil.which("git") is None or shutil.which("bash") is None, reason="needs git and bash")

ENV_TEXT = "# backend settings\nENV=development\nDATABASE_URL=postgresql://u:p@db.example/x\n\nJWT_SECRET=not-a-real-secret\nCORS_ORIGINS=http://localhost:5173"   # no trailing newline on purpose


def make_repo(tmp_path, env_text=ENV_TEXT, ignore=True, track=False):
    (tmp_path / "scripts").mkdir()
    (tmp_path / "backend").mkdir()
    shutil.copy(SCRIPT, tmp_path / "scripts" / "set_storage_key.sh")
    (tmp_path / "backend" / ".env").write_text(env_text)
    subprocess.run(["git", "init", "-q"], cwd=tmp_path, check=True)
    if ignore:
        (tmp_path / ".gitignore").write_text(".env\n.env.*\n")
    if track:
        subprocess.run(["git", "add", "-f", "backend/.env"], cwd=tmp_path, check=True)
    return tmp_path


def run(repo, key=FAKE, args=(), env=None, bash_args=()):
    e = {k: v for k, v in os.environ.items() if k not in ("SHELLOPTS", "BASH_ENV")}
    e.update(env or {})
    return subprocess.run(["bash", *bash_args, str(repo / "scripts" / "set_storage_key.sh"), *args], input=key + "\n", capture_output=True, text=True, cwd=repo, env=e, timeout=30)


def env_path(repo):
    return repo / "backend" / ".env"


def leftovers(repo):
    return [p.name for p in (repo / "backend").iterdir() if p.name != ".env"]


def test_adds_the_key_keeps_every_other_line_and_leaves_no_temp_file(tmp_path):
    repo = make_repo(tmp_path)
    before = env_path(repo).read_text()
    r = run(repo)
    assert r.returncode == 0, r.stderr
    after = env_path(repo).read_text()
    assert after.splitlines() == before.splitlines() + [f"SUPABASE_SERVICE_ROLE_KEY={FAKE}"]    # nothing lost, order kept, one new line
    assert stat.S_IMODE(env_path(repo).stat().st_mode) == 0o600
    assert leftovers(repo) == []
    assert FAKE not in r.stdout and FAKE not in r.stderr and "Saved" in r.stdout


def test_an_empty_or_commented_entry_is_replaced_not_duplicated(tmp_path):
    repo = make_repo(tmp_path, ENV_TEXT + "\nSUPABASE_SERVICE_ROLE_KEY=\nexport SUPABASE_SERVICE_ROLE_KEY=\n# SUPABASE_SERVICE_ROLE_KEY=old-comment\n")
    assert run(repo).returncode == 0
    lines = env_path(repo).read_text().splitlines()
    assert [ln for ln in lines if ln.startswith("SUPABASE_SERVICE_ROLE_KEY")] == [f"SUPABASE_SERVICE_ROLE_KEY={FAKE}"]
    assert "# SUPABASE_SERVICE_ROLE_KEY=old-comment" in lines              # a comment is not an entry
    assert not any(ln.startswith("export SUPABASE_SERVICE_ROLE_KEY") for ln in lines)


def test_a_key_that_is_already_set_is_left_alone_unless_replace_is_asked_for(tmp_path):
    repo = make_repo(tmp_path, ENV_TEXT + f"\nSUPABASE_SERVICE_ROLE_KEY={FAKE}\n")
    before = env_path(repo).read_text()
    r = run(repo, key=FAKE2)
    assert r.returncode == 0 and env_path(repo).read_text() == before and "already set" in r.stdout
    r = run(repo, key=FAKE2, args=("--replace",))
    assert r.returncode == 0
    text = env_path(repo).read_text()
    assert text.count("SUPABASE_SERVICE_ROLE_KEY=") == 1 and FAKE2 in text and FAKE not in text
    assert "JWT_SECRET=not-a-real-secret" in text and leftovers(repo) == []


def test_quotes_only_value_does_not_count_as_set(tmp_path):
    repo = make_repo(tmp_path, ENV_TEXT + '\nSUPABASE_SERVICE_ROLE_KEY=""\n')
    assert run(repo).returncode == 0
    assert env_path(repo).read_text().count("SUPABASE_SERVICE_ROLE_KEY=") == 1 and FAKE in env_path(repo).read_text()


def test_refuses_when_env_is_not_git_ignored_or_is_tracked(tmp_path):
    repo = make_repo(tmp_path / "a", ignore=False) if (tmp_path / "a").mkdir() is None else None
    before = env_path(repo).read_text()
    r = run(repo)
    assert r.returncode != 0 and "not git-ignored" in r.stderr and env_path(repo).read_text() == before and FAKE not in r.stdout + r.stderr
    (tmp_path / "b").mkdir()
    repo2 = make_repo(tmp_path / "b", track=True)
    r = run(repo2)
    assert r.returncode != 0 and ("not git-ignored" in r.stderr or "tracked by Git" in r.stderr) and FAKE not in env_path(repo2).read_text()   # Git does not call a tracked file ignored


@pytest.mark.parametrize("how", ["bash -x", "SHELLOPTS"])
def test_refuses_to_run_under_shell_tracing_and_never_reaches_the_key(tmp_path, how):
    repo = make_repo(tmp_path)
    before = env_path(repo).read_text()
    r = run(repo, bash_args=("-x",)) if how == "bash -x" else run(repo, env={"SHELLOPTS": "xtrace"})
    assert r.returncode != 0 and "tracing is on" in r.stderr
    assert FAKE not in r.stdout + r.stderr and env_path(repo).read_text() == before


@pytest.mark.parametrize("bad", ["short", "notakey" + "x" * 40, "   "])
def test_rejects_things_that_are_not_keys_without_touching_the_file(tmp_path, bad):
    repo = make_repo(tmp_path)
    before = env_path(repo).read_text()
    r = run(repo, key=bad)
    assert r.returncode != 0 and env_path(repo).read_text() == before and leftovers(repo) == []


@pytest.mark.skipif(os.geteuid() == 0, reason="root can read anything")
def test_an_unreadable_env_is_an_error_not_a_file_containing_only_the_key(tmp_path):
    repo = make_repo(tmp_path)
    env_path(repo).chmod(0o200)                       # writable, not readable: grep fails with status 2
    try:
        r = run(repo)
        assert r.returncode != 0 and "Nothing was changed" in r.stderr
    finally:
        env_path(repo).chmod(0o600)
    assert env_path(repo).read_text() == ENV_TEXT and leftovers(repo) == []
    assert FAKE not in r.stdout + r.stderr


def test_the_script_itself_never_prints_passes_or_stores_the_key_elsewhere():
    s = SCRIPT.read_text()
    assert "read -rs" in s and "umask 077" in s and "trap cleanup EXIT" in s
    assert "|| true" not in s.replace("read -rs KEY || true", "")          # the only tolerated one is a closed input stream, before any file work
    for banned in ("echo \"$KEY\"", "echo $KEY", "printf '%s\\n' \"$KEY\"", "curl", "wget", "nc "):
        assert banned not in s
