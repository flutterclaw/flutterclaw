import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const Principal _group = Principal(
  id: 'telegram:-9',
  surface: Surface.group,
  label: 'Somebody',
);

/// What the prompt tells an agent to do by itself, in a runtime with the tools
/// it really has.
void main() {
  late TestRuntime phone;

  setUp(() async => phone = await TestRuntime.open(tearDown: addTearDown));

  Future<String> stableIn(
    String source, {
    Principal by = Principal.owner,
  }) async {
    final session = await phone.newSession(source: source, by: by);
    phone.model.says('hi');
    await phone.ask('hello', sessionId: session.id, by: by);
    return phone.model.requests.last.system.stable;
  }

  test('past chats and routines are named before the agent gives up', () async {
    final stable = await stableIn(SessionSource.app);
    expect(stable, contains('find it with session_search'));
    expect(stable, contains('past conversations'));
    expect(stable, contains('cronjob_manage'));
    // This runtime has no phone that could show a reminder.
    expect(stable, isNot(contains('notify')));
  });

  test('a phone that shows reminders has them for plain ones', () async {
    phone.runtime.tools.register(FakeTool('notify', toolset: 'phone'));
    expect(await stableIn(SessionSource.app), contains('notify'));
  });

  test('others do not hear of tools they cannot use', () async {
    final stable = await stableIn('telegram', by: _group);
    expect(stable, isNot(contains('session_search')));
    expect(stable, isNot(contains('cronjob_manage')));
  });

  test('a tool that is turned off is not named', () async {
    final agent = phone.runtime.agents.defaultAgent;
    await phone.runtime.agents.save(
      agent.copyWith(disabledToolsets: {'automation'}),
    );
    expect(
      await stableIn(SessionSource.app),
      isNot(contains('cronjob_manage')),
    );
  });

  test(
    'lasting facts are to be saved unasked, and single requests not',
    () async {
      final stable = await stableIn(SessionSource.app);
      expect(stable, contains('Save in the same turn, unasked'));
      expect(
        stable,
        contains('Never turn a one-off request into a preference'),
      );
      final tool = phone.model.requests.last.tools.singleWhere(
        (tool) => tool.name == 'memory',
      );
      expect(tool.description, contains('Save unasked'));
      expect(tool.description, contains('never a one-off request'));
    },
  );

  test('others do not hear of a memory they cannot write', () async {
    final stable = await stableIn('telegram', by: _group);
    expect(stable, isNot(contains('unasked')));
  });
}
