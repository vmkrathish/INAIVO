import 'dart:async';
import 'dart:js_interop';

/// The browser's Web Locks API: one holder per name across every tab of this origin; the lock is released when the promise the callback returns settles.
extension type _Locks._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> request(String name, JSFunction callback);
}

@JS('navigator.locks')
external _Locks? get _locks;

Future<T> withRefreshLock<T>(Future<T> Function() body) async {
  final _Locks? locks;
  try { locks = _locks; } catch (_) { return body(); }
  if (locks == null) return body();   // an old browser: fall back to the in-tab single refresh
  final done = Completer<T>();
  final held = locks.request('inaivo-session-refresh', ((JSAny? _) {
    return (() async {
      try { done.complete(await body()); } catch (e, s) { done.completeError(e, s); }
    })().toJS;
  }).toJS);
  unawaited(held.toDart.then((_) {}, onError: (_) {}));
  return done.future;
}
