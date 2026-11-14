/// Password recovery contract. The backend has no recovery endpoint yet (and no SMS/email delivery), so this is NOT activated:
/// it never claims a reset happened. When the backend ships POST /auth/forgot-password, flip [recoveryActive] and call it here.
const bool recoveryActive = false;

enum RecoveryResult { notActivated, sent }

Future<RecoveryResult> requestPasswordRecovery(String identifier) async {
  if (!recoveryActive) return RecoveryResult.notActivated;
  throw UnimplementedError('Wire POST /auth/forgot-password when the backend provides it.');
}
