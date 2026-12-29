from app.core.db import session_factory, set_context
from app.services.notifications import prune
from tests.conftest import osql


def add(uid, title, days, read):
    osql("insert into notifications (recipient_user_id, title, body, notification_type, created_at, read_at) values (:u, :t, 'x', 'TEST', now() - make_interval(days => :d), case when :r then now() end) returning id",
         u=uid, t=title, d=days, r=read)


def run():
    with session_factory()() as db:
        set_context(db, worker=True, auth=True)
        prune(db)
        db.commit()


def titles(uid):
    return [r[0] for r in osql("select title from notifications where recipient_user_id = :u order by title", u=uid)]


def test_old_read_and_anything_past_thirty_are_removed(client, world):
    osql("delete from notifications where recipient_user_id in (:a, :b) returning id", a=world.admin, b=world.salesman)
    add(world.admin, "old-read", 8, True); add(world.admin, "old-unread", 8, False); add(world.admin, "new-read", 1, True)
    for i in range(35):
        add(world.salesman, f"n{i:02d}", 0 if i < 30 else 1, False)
    run()
    assert titles(world.admin) == ["new-read", "old-unread"]
    assert titles(world.salesman) == [f"n{i:02d}" for i in range(30)]


def test_a_person_deletes_only_their_own_notification(client, world):
    from tests.conftest import hdr, login
    for uid, title in ((world.salesman, "mine"), (world.admin, "theirs")):
        add(uid, "del-" + title, 0, False)
    ids = {t: osql("select id from notifications where title = :t", t="del-" + t)[0][0] for t in ("mine", "theirs")}
    head = hdr(login(client, world.users["salesman"])["accessToken"])
    for i in ids.values():
        assert client.delete(f"/api/v1/notifications/{i}", headers=head).status_code == 204
    assert titles(world.salesman).count("del-mine") == 0
    assert titles(world.admin).count("del-theirs") == 1
