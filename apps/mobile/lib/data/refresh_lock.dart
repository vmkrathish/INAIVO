// withRefreshLock(body) runs [body] while no other browser tab of this app is refreshing the session. The saved tokens are shared by every tab of the site, and
// the server ends the whole session when one refresh token is used twice, so two tabs must take turns: the second one then finds the tokens the first one saved.
// Off the web (phone and desktop apps have one process) there is nothing to wait for.
export 'refresh_lock_stub.dart' if (dart.library.js_interop) 'refresh_lock_web.dart';
