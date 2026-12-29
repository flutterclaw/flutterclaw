import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'legacy_home.dart';

/// When the update happens.
final DateTime updateTime = DateTime.utc(2027, 1, 4, 9);

/// A phone with version 1 on it, and then version 2.
final class UpdatedPhone {
  UpdatedPhone() {
    addTearDown(() => directory.deleteSync(recursive: true));
  }

  final Directory directory = Directory.systemTemp.createTempSync('fc_update_');
  late final LegacyHome legacy = LegacyHome(directory);
  final FakeHost host = FakeHost();
  final ScriptedModel model = ScriptedModel();
  final ManualClock clock = ManualClock(updateTime);

  String get home => p.join(directory.path, 'support', 'flutterclaw');

  Future<MigrationReport?> migrate({
    void Function(MigrationProgress progress)? onProgress,
    Future<int?> Function()? readFreeSpace,
    SecretStore? secrets,
    Clock? clock,
  }) => migrateFromVersion1(
    from: LegacySource(
      directory: legacy.path,
      readSecret: legacy.readSecret,
      whatsAppDirectory: legacy.whatsApp,
    ),
    home: home,
    secrets: secrets ?? host.secrets,
    onProgress: onProgress,
    readFreeSpace: readFreeSpace,
    clock: clock ?? this.clock,
  );

  /// Migrates and opens the result.
  Future<LocalRuntime> update() async {
    expect(await migrate(), isNotNull);
    return open();
  }

  Future<LocalRuntime> open() async {
    final runtime = await LocalRuntime.open(
      home: home,
      host: host,
      llm: ({required providers, required credentials, required environment}) =>
          model,
      version: '2.0.0',
      httpClient: MockClient((_) async => http.Response('', 503)),
      clock: clock,
      random: Random(1),
    );
    addTearDown(() => runtime.close(grace: Duration.zero));
    return runtime;
  }

  MigrationReport get report => readMigrationReport(home)!;

  /// Everything in the new home, as text, to look for what must not be there.
  String get newFiles => [
    for (final entry in Directory(home).listSync(recursive: true))
      if (entry is File)
        '${entry.path}\n${String.fromCharCodes(entry.readAsBytesSync())}',
  ].join('\n');
}

/// The conversation as `role: text`, or `kind: text`, with what a person could
/// open. Taken back messages are not in it.
List<String> transcriptOf(ClawRuntime runtime, String sessionId) => [
  for (final message
      in runtime.sessions
          .messages(sessionId, const MessageQuery(limit: 1000))
          .messages)
    if (message.displayKind != 'hidden')
      '${message.displayKind ?? message.role}: ${message.text}',
];

/// All sessions, also those behind others.
List<SessionRecord> sessionsOf(ClawRuntime runtime) => runtime.sessions
    .list(const SessionQuery(limit: 1000, includeChildren: true))
    .sessions;

Iterable<MigrationNotice> noticesOf(
  MigrationReport report,
  MigrationNoticeKind kind,
) => report.notices.where((notice) => notice.kind == kind);

/// Sends [text] and waits for the end of the turn.
Future<void> ask(ClawRuntime runtime, String session, String text) async {
  await runtime.models.connect('fake', apiKey: 'test-key');
  final end = runtime.events
      .where((event) => event is TurnCompleted)
      .first
      .timeout(const Duration(seconds: 5));
  await runtime.prompts.submit(
    PromptSubmission(sessionId: session, submissionId: 'ask-1', text: text),
    by: Principal.owner,
  );
  await end;
}

/// The text of each message, also of the results of tools.
List<String> textsOf(List<LlmMessage> messages) => [
  for (final message in messages)
    [
      for (final part in message.parts)
        switch (part) {
          TextPart(:final text) => text,
          ToolResultPart(:final parts) => [
            for (final part in parts)
              if (part is TextPart) part.text,
          ].join(),
          _ => '',
        },
    ].join(),
];
