/// The screens the person has visited inside the app shell, so the Android Back button can return to the previous one.
/// The app navigates with go_router's `go`, which replaces the page rather than stacking it, so this keeps the history itself.
class NavHistory {
  final List<String> _stack = [];
  static const _max = 30;

  List<String> get entries => List.unmodifiable(_stack);

  /// Record that the shell is now showing [location].
  void visit(String location) {
    if (_stack.isNotEmpty && _stack.last == location) return;
    if (_stack.length >= 2 && _stack[_stack.length - 2] == location) { _stack.removeLast(); return; }   // went back
    _stack.add(location);
    if (_stack.length > _max) _stack.removeAt(0);
  }

  /// The screen to return to, or null when there is none. Removes the current screen from the history.
  String? back() {
    if (_stack.length < 2) return null;
    _stack.removeLast();
    return _stack.last;
  }
}

/// "Press back again to exit": the first press arms the guard, a second press inside [window] confirms the exit.
/// When the window has run out the next press arms it again.
class ExitGuard {
  final Duration window;
  DateTime? _armedAt;
  ExitGuard({this.window = const Duration(seconds: 3)});

  bool get armed => _armedAt != null;

  /// Returns true when this press should exit the app.
  bool press(DateTime now) {
    final at = _armedAt;
    if (at != null && now.difference(at) < window) { _armedAt = null; return true; }
    _armedAt = now;
    return false;
  }

  void disarm() => _armedAt = null;
}
