"""GET /users: each row carries the person's own profile photo id (the same avatar_file_id /auth/me returns), so the Users list can show the real photo.
Only principals who can already read every account get it; office staff and salesmen, who see customers only, never receive photo ids."""
import uuid
from contextlib import contextmanager

from tests.conftest import hdr, login, osql


def token(client, world, key):
    return hdr(login(client, world.users[key])["accessToken"])


@contextmanager
def photo_for(world, user_id):
    """A real user-avatars file row (the avatar column has a foreign key to file_assets) in the disposable test database; removed afterwards."""
    fid = osql("insert into file_assets (bucket_name, object_path, original_filename, mime_type, file_size_bytes, owner_user_id, entity_type, entity_id, upload_status) "
               "values ('user-avatars', :p, 'me.png', 'image/png', 10, :u, 'user_avatar', :u, 'UPLOADED') returning id", p="user-avatars/" + uuid.uuid4().hex, u=user_id)[0][0]
    osql("update users set avatar_file_id = :f where id = :i", f=fid, i=user_id)
    try:
        yield fid
    finally:
        osql("update users set avatar_file_id = null where id = :i", i=user_id)
        osql("delete from file_assets where id = :f", f=fid)


def test_admin_list_includes_the_profile_photo_id_and_null_when_there_is_none(client, world):
    with photo_for(world, world.office) as photo:
        def listed(key):   # look the person up by phone: other tests add many users, so the first page is not guaranteed to hold them
            items = client.get(f"/api/v1/users?search={world.users[key]}", headers=token(client, world, "admin")).json()["items"]
            return next(r for r in items if r["phone"] == world.users[key])
        assert listed("office")["avatarFileId"] == str(photo)
        assert listed("salesman")["avatarFileId"] is None
        detail = client.get(f"/api/v1/users/{world.office}", headers=token(client, world, "admin")).json()
        assert detail["avatarFileId"] == str(photo)                      # the detail page agrees with the list


def test_staff_who_only_see_customers_never_receive_photo_ids(client, world):
    with photo_for(world, world.cust_user1):
        for key in ("office", "salesman"):
            page = client.get("/api/v1/users?role=CUSTOMER&limit=200", headers=token(client, world, key)).json()
            assert all(r["avatarFileId"] is None for r in page["items"]), key
            assert key != "office" or page["items"]                      # office staff do see customers (so the check above is not vacuous); a salesman's view is route-scoped
