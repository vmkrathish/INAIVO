import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One push as the app needs it: what to show, and which record it is about.
typedef PushNote = ({String title, String body, Map<String, dynamic> data});

/// The phone's side of push notifications. Null (tests, web, desktop) means push is off and nothing is asked of the person.
abstract class PushDevice {
  /// Asks permission if needed and returns this phone's address, or null when push cannot be used.
  Future<String?> register();
  /// The address already known, without asking anything.
  Future<String?> currentToken();
  Stream<String> get tokenChanges;
  /// Arrived while the app is open (Android shows nothing itself then).
  Stream<PushNote> get foreground;
  /// The person tapped a notification: its data.
  Stream<Map<String, dynamic>> get opened;
}

final pushProvider = Provider<PushDevice?>((_) => null);

/// The screen a notification is about; the dashboard when it is about nothing in particular. The router still applies the role rules.
String pushPath(Map<String, dynamic> data) {
  final id = '${data['referenceId'] ?? ''}';
  const screens = {'order': 'orders', 'invoice': 'invoices', 'route_dispatch': 'dispatches', 'product': 'products', 'payment': 'payments', 'delivery': 'deliveries', 'query': 'queries'};
  if ('${data['referenceType'] ?? ''}'.toLowerCase() == 'return') return '/returns';   // returns open from their list
  if ('${data['referenceType'] ?? ''}'.toLowerCase() == 'stock') return '/inventory/stock';
  final screen = screens['${data['referenceType'] ?? ''}'.toLowerCase()];
  return screen == null || !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id) ? '/' : '/$screen/$id';
}

class FirebasePush implements PushDevice {
  String? _token;
  late final Future<bool> _ready = Firebase.initializeApp().then((_) => true).catchError((Object _) => false);   // a build without google-services.json just has no push
  FirebaseMessaging get _fm => FirebaseMessaging.instance;

  @override
  Future<String?> register() async {
    if (!await _ready) return null;
    try {
      final s = await _fm.requestPermission();
      if (s.authorizationStatus == AuthorizationStatus.denied) return null;
      return _token = await _fm.getToken();
    } catch (_) { return null; }   // no Google Play services or no network: the app works without push
  }

  @override
  Future<String?> currentToken() async => _token;

  @override
  Stream<String> get tokenChanges async* {
    if (await _ready) yield* _fm.onTokenRefresh.map((t) => _token = t);
  }

  @override
  Stream<PushNote> get foreground async* {
    if (await _ready) yield* FirebaseMessaging.onMessage.map((m) => (title: m.notification?.title ?? 'INAIVO', body: m.notification?.body ?? '', data: m.data));
  }

  @override
  Stream<Map<String, dynamic>> get opened async* {
    if (!await _ready) return;
    final first = await _fm.getInitialMessage();   // the tap that started a closed app
    if (first != null) yield first.data;
    yield* FirebaseMessaging.onMessageOpenedApp.map((m) => m.data);
  }
}
