import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The tools of the browser on a phone that has nothing else.
final class BrowserKit {
  BrowserKit(
    WebViews views, {
    Set<String> allowed = const {},
    HostLookup? lookup,
    Duration idle = const Duration(minutes: 10),
  }) : phone = WebPhone(views) {
    tools = PhoneTools(
      phone,
      tools: browserTools(
        addresses: WebAddresses(
          allowedHosts: () => allowed,
          lookup: lookup ?? (_) async => [InternetAddress('93.184.216.34')],
        ),
        idle: idle,
      ),
      agentName: (_) => 'Ada',
    );
  }

  final WebPhone phone;
  late final PhoneTools tools;
  final Directory workspace = Directory.systemTemp.createTempSync('fc_web_');

  Future<ToolResult> call(
    String name, [
    JsonMap arguments = const {},
    String session = 's1',
    CancelToken? cancel,
  ]) => tools.run(_callOf(name, arguments, session, cancel));

  /// What the user reads before they decide about it.
  Future<ToolActionSummary> card(String name, JsonMap arguments) =>
      tools.describe(_callOf(name, arguments, 's1', null));

  HostToolCall _callOf(
    String name,
    JsonMap arguments,
    String session,
    CancelToken? cancel,
  ) => HostToolCall(
    name: name,
    arguments: arguments,
    context: ToolContext(
      agentId: 'main',
      sessionId: session,
      turnId: 't1',
      principal: Principal.owner,
      workspace: workspace.path,
      cancel: cancel ?? CancelToken(),
    ),
  );

  /// The text of a call that must work.
  Future<String> text(
    String name, [
    JsonMap arguments = const {},
    String session = 's1',
  ]) async {
    final result = await call(name, arguments, session);
    if (result.isError) throw StateError('$name: ${result.text}');
    return result.text;
  }

  Future<void> writeFile(String name, List<int> bytes) =>
      File('${workspace.path}/$name').writeAsBytes(bytes);

  Future<void> dispose() async {
    await tools.close();
    workspace.deleteSync(recursive: true);
  }
}

/// The reference of the first line of [outline] that contains [words].
String refIn(String outline, String words) {
  for (final line in outline.split('\n')) {
    final at = line.indexOf(words);
    if (at < 0) continue;
    final refs = RegExp(r'\[(e\d+)\]').allMatches(line.substring(0, at));
    if (refs.isNotEmpty) return refs.last[1]!;
  }
  throw StateError('No reference for "$words" in:\n$outline');
}

final class WebPhone implements Phone {
  WebPhone(this.webViews);

  @override
  final WebViews? webViews;

  @override
  bool isOnScreen = true;

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
