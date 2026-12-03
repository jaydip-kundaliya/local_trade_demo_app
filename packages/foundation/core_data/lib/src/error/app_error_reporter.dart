import 'dart:developer' as developer;

/// Local diagnostics. Never log exception messages or financial payloads.
abstract final class AppErrorReporter {
  static void report(String operation, Object error, StackTrace stack,
      {int level = 1000}) {
    developer.log(
      '$operation failed (${error.runtimeType})',
      name: '021_trade',
      level: level,
      stackTrace: stack,
    );
  }
}
