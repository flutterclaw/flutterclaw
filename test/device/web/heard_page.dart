import 'package:flutterclaw/device/web/web_engine.dart';

/// Writes down what a page tells, and allows everything.
final class HeardPage implements PageListener {
  final List<String> told = [];
  bool isShown = false;

  @override
  Future<bool> mayOpen(Uri address, {required bool isMainFrame}) async => true;

  @override
  Future<bool> mayLoad(Uri address, {required bool isMainFrame}) async {
    told.add('load ${address.pathSegments.last}');
    return true;
  }

  @override
  void onWindowAsked() => told.add('window asked');

  @override
  bool onWindow(Uri? address) {
    told.add('window $address');
    return isShown;
  }

  @override
  bool onDialog(String text) => isShown;

  /// Our own questions, with their answers.
  final Map<String, String> answers = {};

  @override
  String? answerTo(String question) => answers[question];

  @override
  bool onFileChooser() => isShown;

  @override
  void onStarted() {}

  @override
  void onMoved(Uri address) {}

  @override
  void onFinished() {}

  @override
  void onFailed(String reason) {}

  @override
  void onTitle(String title) {}

  @override
  void onDownload(Uri? address, String name) => told.add('file $name');

  @override
  void onCrashed() {}
}
