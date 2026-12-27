import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';

export '../../support/app_harness.dart';

Place chatAt(ChatRef chat, {bool withDetails = false}) => Place(
  trails: {
    Destination.chats: [ChatSpot(chat), if (withDetails) ChatDetailsSpot(chat)],
  },
);

/// A new chat with an agent of this phone.
ChatRef newChat([String agentId = 'default', String machineId = 'phone']) =>
    ChatRef.unborn(machineId: machineId, agentId: agentId);

const smallLooks = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

/// The message field of the chat on the screen.
Finder field() => find.byType(EditableText).last;

extension Writing on WidgetTester {
  /// What is in the message field.
  String get written => widget<EditableText>(field()).controller.text;

  Future<void> write(String text) async {
    await enterText(field(), text);
    await pump();
    await tap(find.bySemanticsLabel('Send'));
    await pump();
  }

  /// Lets [time] pass without waiting for what never rests.
  Future<void> play(Duration time) async {
    const step = Duration(milliseconds: 100);
    for (var past = Duration.zero; past < time; past += step) {
      await pump(step);
    }
  }
}

extension ChatOfRef on FakeMachine {
  /// The chat behind [ref], also when nobody has written in it yet.
  FakeChat chatAt(ChatRef ref) => openChat(ref.agentId, ref.chatId);
}

/// One of every kind, without the words of a language.
ChatFailure failure(
  FailureKind kind, {
  DateTime? retryAt,
  bool canContinue = false,
  bool? canRetry,
}) => ChatFailure(
  id: 'failure ${kind.name}',
  kind: kind,
  provider: 'anthropic',
  model: 'claude-opus-4',
  detail: 'HTTP 500: internal error',
  retryAt: retryAt,
  canContinue: canContinue,
  // What was begun must not be done twice.
  canRetry: canRetry ?? !canContinue,
);

const lookOfTests = FcLook(DesignLanguage.material);

/// Brings the account of [failure] into the state in which it fails.
void breakAccount(TestApp app, FailureKind kind) {
  final accounts = app.thisPhone.accounts.all;
  accounts.value = [
    for (final account in accounts.value)
      if (account.id == 'anthropic')
        accountNamed(
          account.id,
          account.name,
          isConnected: kind != FailureKind.noAccount,
          problem: switch (kind) {
            FailureKind.accountRefused => const LlmException(
              LlmFailure.auth,
              'invalid key',
            ),
            FailureKind.noCredit => const LlmException(
              LlmFailure.billing,
              'no credit',
            ),
            _ => null,
          },
        )
      else
        account,
  ];
}
