import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import '../app/services/log_book.dart';
import 'core/surroundings.dart';
import 'errors/error_net.dart';
import 'running_app.dart';

/// Starts the app of this process. There is one for as long as the process
/// lives, with or without a window.
Future<void> startApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  Logger.root.level = Level.INFO;
  // `flutter run` shows what the system logs, and the tests on devices keep it.
  final log = LogBook(echo: kDebugMode ? debugPrint : null)..listen();
  catchErrors();
  await RunningApp(
    await Surroundings.ofSystem(),
    log: log,
    show: runApp,
  ).start();
}
