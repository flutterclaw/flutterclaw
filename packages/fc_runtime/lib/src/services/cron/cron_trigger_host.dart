import '../../api/cron.dart';

/// What the parts of the cron service ask of `LocalCron`.
abstract interface class CronTriggerHost {
  bool get isEnabled;

  bool isRunning(String jobId);

  /// The next regular time of [job]. For one that waits for something, that is
  /// the next look at a page or file, and null for what comes by itself.
  DateTime? nextTime(CronJob job);

  void launch(CronJob job, CronRun run);

  void pause(CronJob job, String reason);

  /// [job] changed. With [isDue] its time may have come.
  void changed(CronJob job, {bool isDue = false});
}
