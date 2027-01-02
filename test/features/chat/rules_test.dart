import 'package:fc_phone/fc_phone.dart' show PhoneTools, deviceTools;
import 'package:fc_phone/testing.dart' show FakePhone;
import 'package:fc_runtime/testing.dart' show FakeHost, TestRuntime;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/empty/ideas.dart';
import 'package:flutterclaw/features/chat/lines/presence.dart';
import 'package:flutterclaw/features/chat/lines/remedy.dart';

import 'support.dart';

void main() {
  final now = DateTime(2026, 3, 18, 9, 41);

  WayOut way(
    FailureKind kind, {
    bool isPhone = true,
    Set<Ability> can = const {Ability.chooseModel, Ability.compact},
    bool canContinue = false,
    bool? canRetry,
    bool isRepaired = false,
    DateTime? retryAt,
  }) => WayOut.of(
    failure(
      kind,
      canContinue: canContinue,
      canRetry: canRetry,
      retryAt: retryAt,
    ),
    info: MachineInfo(name: 'M', version: '1', abilities: can),
    isPhone: isPhone,
    hasBilling: isPhone,
    now: now,
    isRepaired: isRepaired,
  );

  test('every failure of the phone has a way out', () {
    expect(
      {for (final kind in FailureKind.values) kind: way(kind).first},
      {
        FailureKind.noAccount: Remedy.addAccount,
        FailureKind.accountRefused: Remedy.openAccount,
        FailureKind.noCredit: Remedy.openBilling,
        FailureKind.rateLimited: Remedy.tryAgain,
        FailureKind.overloaded: Remedy.tryAgain,
        FailureKind.modelUnavailable: Remedy.chooseModel,
        FailureKind.tooLong: Remedy.summarize,
        FailureKind.refused: Remedy.chooseModel,
        FailureKind.noConnection: Remedy.tryAgain,
        FailureKind.timeout: Remedy.tryAgain,
        FailureKind.stepLimit: Remedy.tryAgain,
        FailureKind.interrupted: Remedy.tryAgain,
        FailureKind.other: Remedy.tryAgain,
      },
    );
  });

  test('accounts of another machine are not in this app', () {
    for (final kind in [FailureKind.accountRefused, FailureKind.noCredit]) {
      final there = way(kind, isPhone: false);
      expect(
        (there.first, there.second),
        (Remedy.chooseModel, Remedy.tryAgain),
        reason: kind.name,
      );
      final fixed = way(kind, isPhone: false, can: const {});
      expect((fixed.first, fixed.second), (Remedy.tryAgain, null));
    }
    expect(way(FailureKind.noAccount, isPhone: false).first, Remedy.tryAgain);
  });

  test('nothing is done twice, and there is a way out all the same', () {
    for (final kind in FailureKind.values) {
      for (final canContinue in [true, false]) {
        for (final isRepaired in [true, false]) {
          final out = way(
            kind,
            canContinue: canContinue,
            canRetry: false,
            isRepaired: isRepaired,
          );
          expect(out.first, isNotNull, reason: kind.name);
          expect([out.first, out.second], isNot(contains(Remedy.tryAgain)));
        }
      }
    }
    expect(way(FailureKind.timeout, canContinue: true).first, Remedy.goOn);
  });

  test('after a repair the agent begins again', () {
    for (final (kind, repair) in const [
      (FailureKind.noAccount, Remedy.addAccount),
      (FailureKind.accountRefused, Remedy.openAccount),
      (FailureKind.noCredit, Remedy.openBilling),
      (FailureKind.modelUnavailable, Remedy.chooseModel),
      (FailureKind.refused, Remedy.chooseModel),
    ]) {
      final before = way(kind);
      expect(before.first, repair, reason: kind.name);
      final after = way(kind, isRepaired: true);
      expect(
        (after.first, after.second),
        (Remedy.tryAgain, repair),
        reason: kind.name,
      );
    }
  });

  test('another model does not wait for the limit of the last one', () {
    final later = now.add(const Duration(hours: 1));
    final out = way(FailureKind.rateLimited, retryAt: later, isRepaired: true);
    expect(out.retryAt, isNull);
    expect((out.first, out.second), (Remedy.tryAgain, Remedy.chooseModel));
  });

  test('only offers what the machine can do', () {
    expect(way(FailureKind.tooLong, can: const {}).first, Remedy.newChat);
    expect(way(FailureKind.refused, can: const {}).first, isNull);
  });

  test('a short limit counts down until it is over', () {
    final later = now.add(const Duration(minutes: 1));
    expect(way(FailureKind.rateLimited, retryAt: later).retryAt, later);
    final before = now.subtract(const Duration(minutes: 1));
    expect(way(FailureKind.rateLimited, retryAt: before).retryAt, isNull);
  });

  test('a long limit says when it ends and does not take the way away', () {
    final later = now.add(const Duration(hours: 3));
    for (final kind in [FailureKind.rateLimited, FailureKind.noCredit]) {
      final out = way(kind, retryAt: later);
      expect((out.first, out.endsAt), (way(kind).first, later));
      expect(out.retryAt, isNull);
      expect(way(kind, retryAt: now).endsAt, isNull);
    }
    // Near its end it is still the same limit.
    final old = ChatFailure(
      id: 'old',
      at: now.subtract(const Duration(hours: 3)),
      kind: FailureKind.rateLimited,
      canRetry: true,
      retryAt: now.add(const Duration(seconds: 50)),
    );
    final out = WayOut.of(
      old,
      info: const MachineInfo(name: 'M', version: '1'),
      isPhone: true,
      hasBilling: true,
      now: now,
    );
    expect((out.first, out.endsAt), (Remedy.tryAgain, old.retryAt));
  });

  group('ideas', () {
    const all = MachineInfo(
      name: 'M',
      version: '1',
      abilities: {Ability.attachments, Ability.routines},
    );
    test('are at most four, and about what the agent has', () {
      expect(
        ideasFor(
          info: all,
          tools: {'calendar', 'web_search', 'cronjob_manage'},
          seesImages: true,
        ),
        [Idea.day, Idea.photo, Idea.search, Idea.remind],
      );
      expect(ideasFor(info: all, tools: {}, seesImages: false), [
        Idea.file,
        Idea.write,
        Idea.can,
      ]);
    });
    test('know the tools by the names the runtime gives them', () async {
      final phone = FakePhone();
      final server = await TestRuntime.open(
        tearDown: addTearDown,
        host: FakeHost(tools: PhoneTools(phone, tools: deviceTools()).tools),
      );
      final names = {
        for (final tool in server.runtime.tools.toolsOf('default'))
          if (tool.isEnabled && tool.isAvailable) tool.descriptor.name,
      };
      List<Idea> ideas(Set<String> tools) =>
          ideasFor(info: all, tools: tools, seesImages: false);
      // Each of them is enough for a reminder.
      for (final name in ['cronjob_manage', 'notify']) {
        expect(names, contains(name));
        expect(ideas({name}), contains(Idea.remind), reason: name);
      }
      expect(ideas(names), contains(Idea.remind));
    });
    test('begin with the user, if the agent knows nothing about them', () {
      List<Idea> ideas(Set<String> tools, {required bool knowsUser}) =>
          ideasFor(
            info: all,
            tools: tools,
            seesImages: false,
            knowsUser: knowsUser,
          );
      expect(ideas({'memory'}, knowsUser: false).first, Idea.meet);
      expect(ideas({'memory'}, knowsUser: true), isNot(contains(Idea.meet)));
      // Its memory is turned off, so it would forget the answers.
      expect(ideas({}, knowsUser: false), isNot(contains(Idea.meet)));
    });
    test('promise nothing about a machine that does not tell', () {
      expect(ideasFor(info: all, tools: null, seesImages: null), [
        Idea.remind,
        Idea.file,
        Idea.write,
        Idea.can,
      ]);
    });
  });

  group('the user looks at a chat', () {
    const chat = ChatRef(machineId: 'm', agentId: 'a', chatId: 'c');
    const standing = Standing.inDestination(Destination.chats, 1);
    final place = chatAt(chat);

    test('that is open', () {
      expect(isLookedAt(chat, standing, place), isTrue);
    });
    test('also with its details', () {
      expect(
        isLookedAt(chat, standing, chatAt(chat, withDetails: true)),
        isTrue,
      );
    });
    test('but not from another tab, or below something else', () {
      expect(isLookedAt(chat, standing, place.at(Destination.agents)), isFalse);
      expect(
        isLookedAt(chat, standing, place.covered(const SettingsCover())),
        isFalse,
      );
      final other = place.opened(const AgentSpot('m', 'a'), from: standing);
      expect(isLookedAt(chat, standing, other), isFalse);
    });
  });
}
