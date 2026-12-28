import 'dart:convert';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutterclaw/words/words.dart' show DurationWords;

import 'support.dart';

/// What the user opens to see the steps of the chat about Lisbon.
final Finder _worked = find.textContaining(
  shownWords.duration(const Duration(minutes: 1, seconds: 48)),
);

void main() {
  Future<TestApp> show(
    WidgetTester tester,
    FcLook look,
    Place Function(TestApp app) at, {
    void Function(TestApp app)? prepare,
  }) async {
    final app = TestApp()..fillWithSamples();
    prepare?.call(app);
    await app.pump(tester, at: at(app), look: look, picture: true);
    expect(tester.takeException(), isNull);
    return app;
  }

  for (final look in AppLooks.all) {
    testWidgets('finished, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref),
      );
      await tester.shoot('chat/finished ${look.name}');
    });

    testWidgets('empty, ${look.name}', (tester) async {
      await show(tester, look, (app) => chatAt(newChat()));
      await tester.shoot('chat/empty ${look.name}');
    });

    testWidgets('asking, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(
          const ChatRef(
            machineId: 'phone',
            agentId: 'default',
            chatId: 'dentist',
          ),
        ),
      );
      await tester.shoot('chat/asking ${look.name}');
    });

    testWidgets('details, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref, withDetails: true),
      );
      await tester.shoot('chat/details ${look.name}');
    });
  }

  for (final look in [AppLooks.iPad, AppLooks.tablet]) {
    testWidgets('next to its details, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref),
        prepare: (app) => app.preferences.showDetails.value = true,
      );
      await tester.shoot('chat/beside ${look.name}');
    });
  }

  for (final look in smallLooks) {
    testWidgets('running, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(
          const ChatRef(
            machineId: 'phone',
            agentId: 'nova',
            chatId: 'heat-pumps',
          ),
        ),
      );
      await tester.shoot('chat/running ${look.name}');
    });

    testWidgets('read only, ${look.name}', (tester) async {
      await show(tester, look, (app) => chatAt(app.chatNamed('Ben').ref));
      await tester.shoot('chat/read only ${look.name}');
    });

    testWidgets('a code change, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(
          const ChatRef(
            machineId: 'studio',
            agentId: 'rune',
            chatId: 'nightly-build',
          ),
        ),
      );
      await tester.shoot('chat/change ${look.name}');
    });

    testWidgets('a long file, ${look.name}', (tester) async {
      const line = '10:42:07 compiled lib/part.dart in 12 ms\n';
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref),
        prepare: (app) => app
            .chatNamed('Trip to Lisbon')
            .add(
              AgentReply(
                id: 'log',
                files: [
                  FakeFile(
                    id: 'build',
                    name: 'build.log',
                    mimeType: 'text/plain',
                    bytes: utf8.encode(line * 15000),
                  ),
                ],
              ),
            ),
      );
      await tester.tap(find.text('build.log'));
      await tester.pumpAndSettle();
      await tester.shoot('chat/file ${look.name}');
    });

    testWidgets('gone, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(
          const ChatRef(machineId: 'studio', agentId: 'default', chatId: 'x'),
        ),
      );
      await tester.shoot('chat/gone ${look.name}');
    });

    testWidgets('failed to load, ${look.name}', (tester) async {
      const chat = ChatRef(
        machineId: 'studio',
        agentId: 'default',
        chatId: 'new',
      );
      await show(
        tester,
        look,
        (app) => chatAt(chat),
        prepare: (app) => app.studio
            .chatAt(chat)
            .show(
              const Timeline(
                state: TimelineState.failed,
                trouble: Trouble(TroubleKind.unreachable),
              ),
            ),
      );
      await tester.shoot('chat/failed ${look.name}');
    });

    testWidgets('loading, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref),
        prepare: (app) =>
            app.chatNamed('Trip to Lisbon').show(const Timeline()),
      );
      await tester.shoot('chat/loading ${look.name}');
    });

    testWidgets('strips, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(
          const ChatRef(
            machineId: 'phone',
            agentId: 'nova',
            chatId: 'heat-pumps',
          ),
        ),
        prepare: (app) {
          final chat = app.machine.allChats.firstWhere(
            (chat) => chat.ref.chatId == 'heat-pumps',
          );
          chat
            ..add(
              const UserMessage(
                id: 'q1',
                text: 'And check whether the noise is allowed at night.',
                send: Queued(),
              ),
            )
            ..add(
              const UserMessage(
                id: 'q2',
                text: 'Then write a mail to the landlord.',
                send: Queued(),
              ),
            );
        },
      );
      await tester.shoot('chat/strips ${look.name}');
    });

    testWidgets('earlier, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref),
      );
      await tester.dragUntilVisible(
        _worked,
        find.byType(FcTranscript),
        const Offset(0, 300),
      );
      // The first message is above it, and nothing lies under the bar.
      await tester.drag(find.byType(FcTranscript), const Offset(0, 900));
      await tester.pumpAndSettle();
      await tester.shoot('chat/earlier ${look.name}');
      await tester.tap(_worked.first);
      await tester.pumpAndSettle();
      await tester.shoot('chat/steps ${look.name}');
    });

    testWidgets('writing, ${look.name}', (tester) async {
      final app = await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('What the lease says about pets').ref),
        prepare: (app) {
          app.outside.chosen = const [
            FakeFile(
              id: 'lease',
              name: 'Lease 2024.pdf',
              mimeType: 'application/pdf',
              size: 840000,
            ),
          ];
          app
              .chatNamed('What the lease says about pets')
              .add(
                const UserMessage(
                  id: 'lost',
                  text: 'And a second cat?',
                  send: NotSent(Trouble(TroubleKind.timeout)),
                ),
              );
        },
      );
      await tester.tap(find.bySemanticsLabel(shownWords.chatAdd));
      await tester.pumpAndSettle();
      await tester.shoot('chat/add ${look.name}');
      await tester.tap(find.text(shownWords.chatFiles).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).last, 'Compare it with');
      await tester.pumpAndSettle();
      expect(app.outside.calls, isNotEmpty);
      await tester.shoot('chat/writing ${look.name}');
    });

    testWidgets('commands, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref),
        prepare: (app) => app.chatNamed('Trip to Lisbon').commandOptions = [
          CommandOption(
            name: 'model',
            description: shownText(
              'Choose another model',
              (say) => say('Show or change the model of this chat'),
            ),
            argumentHint: '<name>',
          ),
          CommandOption(
            name: 'compact',
            description: shownText(
              'Summarize this chat',
              (say) =>
                  say('Summarize the older messages to make room for new ones'),
            ),
          ),
          CommandOption(
            name: 'usage',
            description: shownText(
              'What this chat has used',
              (say) =>
                  say('Show how much of this chat the model can still take in'),
            ),
          ),
          const CommandOption(
            name: 'trip-planner',
            description: 'Plans a trip day by day',
            isSkill: true,
          ),
        ],
      );
      await tester.enterText(find.byType(EditableText).last, '/');
      await tester.pumpAndSettle();
      await tester.shoot('chat/commands ${look.name}');
    });

    testWidgets('notices, ${look.name}', (tester) async {
      await show(
        tester,
        look,
        (app) => chatAt(app.chatNamed('Trip to Lisbon').ref),
        prepare: (app) => app
            .chatNamed('Trip to Lisbon')
            .show(
              const Timeline(
                state: TimelineState.current,
                items: [
                  ChatNotice(id: '1', kind: NoticeKind.compacted),
                  ChatNotice(
                    id: '2',
                    kind: NoticeKind.modelChanged,
                    text: 'Claude Haiku 5',
                  ),
                  UserMessage(id: '3', text: '/usage', origin: 'telegram'),
                  ChatNotice(
                    id: '4',
                    kind: NoticeKind.commandOutput,
                    text:
                        '**This chat** has used 48,200 tokens.\n\n'
                        '| Model | Tokens |\n|---|---|\n| Sonnet | 40,100 |\n'
                        '| Haiku | 8,100 |',
                  ),
                  ChatNotice(
                    id: '5',
                    kind: NoticeKind.warning,
                    text: 'The disk of the machine is almost full.',
                  ),
                  UserMessage(id: '6', text: 'Go on', wasSteering: true),
                  AgentReply(
                    id: '7',
                    text: 'The first part is done, and the second one would',
                    end: ReplyEnd.cut,
                  ),
                ],
              ),
            ),
      );
      await tester.shoot('chat/notices ${look.name}');
    });

    for (final group in const [
      [
        FailureKind.noAccount,
        FailureKind.accountRefused,
        FailureKind.noCredit,
        FailureKind.tooLong,
      ],
      [
        FailureKind.rateLimited,
        FailureKind.modelUnavailable,
        FailureKind.stepLimit,
        FailureKind.other,
      ],
    ]) {
      testWidgets('${group.first.name}, ${look.name}', (tester) async {
        final app = TestApp()..fillWithSamples();
        final chat = app.chatNamed('Trip to Lisbon');
        for (final (index, kind) in group.indexed) {
          breakAccount(app, kind);
          chat.show(
            Timeline(
              items: [
                const UserMessage(id: 'm', text: 'Book the hotel in Alfama.'),
                failure(
                  kind,
                  canContinue: kind == FailureKind.stepLimit,
                  retryAt: kind == FailureKind.rateLimited
                      ? DateTime.now().add(const Duration(minutes: 12))
                      : null,
                ),
              ],
              state: TimelineState.current,
            ),
          );
          if (index == 0) {
            await app.pump(
              tester,
              at: chatAt(chat.ref),
              look: look,
              picture: true,
            );
          }
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.shoot('chat/failure ${kind.name} ${look.name}');
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
