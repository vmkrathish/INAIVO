Future<T> withRefreshLock<T>(Future<T> Function() body) => body();
