import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Google sign-in through Firebase Authentication, used ONLY to obtain a verified Google identity.
/// The Firebase ID token is sent to the INAIVO backend (POST /auth/google), which verifies it and issues INAIVO's own session.
/// The Firebase session is signed out straight away, so INAIVO keeps control of sessions and permissions.
///
/// Configuration (public app identifiers, not secrets; never hard-coded):
///   Android: android/app/google-services.json from the Firebase console (git-ignored), package com.inaivo.app.
///   Web:     --dart-define=FIREBASE_API_KEY=... FIREBASE_AUTH_DOMAIN=... FIREBASE_PROJECT_ID=... FIREBASE_APP_ID=... [FIREBASE_MESSAGING_SENDER_ID=...]
enum GoogleFailureKind { notConfigured, cancelled, popupBlocked, network, failed }

class GoogleSignInFailure implements Exception {
  final GoogleFailureKind kind;
  final String message;
  const GoogleSignInFailure(this.kind, this.message);
  @override String toString() => 'GoogleSignInFailure($kind)';
}

const _notConfigured = GoogleSignInFailure(GoogleFailureKind.notConfigured, 'Google sign-in is not set up for this app yet.');

const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _senderId = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');

GoogleSignInFailure mapFirebaseAuthCode(String code) => switch (code) {
  'popup-closed-by-user' || 'cancelled-popup-request' || 'web-context-canceled' || 'canceled' || 'user-cancelled' =>
    const GoogleSignInFailure(GoogleFailureKind.cancelled, 'Google sign-in was cancelled.'),
  'popup-blocked' => const GoogleSignInFailure(GoogleFailureKind.popupBlocked, 'Your browser blocked the Google window. Allow pop-ups for this site, then try again.'),
  'network-request-failed' => const GoogleSignInFailure(GoogleFailureKind.network, 'Could not reach Google. Check your connection and try again.'),
  _ => const GoogleSignInFailure(GoogleFailureKind.failed, 'Google sign-in did not complete. Please try again.'),
};

Future<void> _ensureFirebase() async {
  if (Firebase.apps.isNotEmpty) return;
  if (kIsWeb) {
    if (_apiKey.isEmpty || _authDomain.isEmpty || _projectId.isEmpty || _appId.isEmpty) throw _notConfigured;
    await Firebase.initializeApp(options: const FirebaseOptions(apiKey: _apiKey, authDomain: _authDomain, projectId: _projectId, appId: _appId, messagingSenderId: _senderId));
  } else {
    await Firebase.initializeApp();   // reads google-services.json; throws when the file was never added
  }
}

/// Opens Google's account chooser and returns a fresh Firebase ID token.
Future<String> googleIdToken() async {
  try {
    await _ensureFirebase();
    final auth = FirebaseAuth.instance;
    final provider = GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'});
    final cred = kIsWeb ? await auth.signInWithPopup(provider) : await auth.signInWithProvider(provider);
    final token = await cred.user?.getIdToken(true);
    await auth.signOut().catchError((_) {});
    if (token == null) throw mapFirebaseAuthCode('unknown');
    return token;
  } on GoogleSignInFailure {
    rethrow;
  } on FirebaseAuthException catch (e) {
    throw mapFirebaseAuthCode(e.code);
  } on FirebaseException {
    throw _notConfigured;
  } catch (_) {
    throw kIsWeb ? mapFirebaseAuthCode('unknown') : _notConfigured;
  }
}

/// Overridable in tests.
final googleTokenProvider = Provider<Future<String> Function()>((ref) => googleIdToken);
