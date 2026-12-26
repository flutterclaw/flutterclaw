/// Placeholder until the native bridge in `packages/fc_native` takes over.
class LiveActivityService {
  static Future<void> startActivity({
    required String host,
    required int port,
    required String model,
  }) async {}

  static Future<void> startActivityWithError({
    required String host,
    required int port,
    required String model,
    required String errorMessage,
  }) async {}

  static Future<void> updateActivity({
    required bool isRunning,
    required String status,
    required int tokensProcessed,
    required String model,
    required int sessionCount,
    DateTime? lastMessageAt,
    required int uptimeSeconds,
    String? errorMessage,
  }) async {}

  static Future<void> endActivity() async {}

  static Future<bool> isActivityActive() async => false;

  static Future<void> endAllActivities() async {}
}
