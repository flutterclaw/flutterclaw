import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:test/test.dart';

/// Tables that grow with every message for as long as the app is used.
const List<String> _growing = [
  'messages',
  'session_admissions',
  'deliveries',
  'subagents',
];

/// Conversations are kept for ever, and queries run on a phone. Whatever happens
/// while a turn runs must not become slower with the age of the installation.
void main() {
  test('no query reads a table that grows from end to end', () {
    final now = DateTime.utc(2027);
    final store = StateStore.memory();
    addTearDown(store.close);
    void newSession(String id) => store.sessions.create(
      NewSession(requestId: id, key: 'key-$id'),
      id: id,
      agentId: 'default',
      workspace: '/w',
      principalId: 'owner',
      now: now,
    );
    int say(String text) => store.messages.append(
      'a',
      MessageDraft(role: 'user', at: now, text: text),
    );
    void admit(String id) => store.admissions.admit(
      PromptSubmission(sessionId: 'a', submissionId: id, text: id),
      id: id,
      agentId: 'default',
      by: Principal.owner,
      epoch: 1,
      now: now,
    );

    newSession('a');
    say('one');
    final second = say('two');
    final messages = store.messages
      ..compact(
        'a',
        firstKeptId: second,
        summary: MessageDraft(
          role: 'user',
          at: now,
          text: 'sum',
          displayKind: 'compaction',
        ),
      )
      ..history('a')
      ..ofTurn('a', 't')
      ..lastBegunWith('[', {'a'})
      ..find('a', second)
      ..findExternal('a', 'x')
      ..page('a', const MessageQuery())
      ..page('a', MessageQuery(beforeId: second))
      ..page('a', MessageQuery(afterId: second))
      ..page('a', const MessageQuery(includeInactive: true))
      ..mediaOfAgent('default', hashPrefix: 'abcdef01')
      ..omitMedia(second)
      ..setModelText(second, 'two')
      ..reveal(second, text: 'three', apiText: 'three');
    store.transcript
      ..lastPlace('a')
      ..mentioning('one', 'a', after: 0, upTo: 9, limit: 10)
      ..callsBefore('a', 9).isEmpty
      ..wasExecuted('a', 'x', 0)
      ..isSaid('a', 'one');
    admit('p1');
    admit('p2');
    final admissions = store.admissions
      ..runnableSessions()
      ..claimNext('a', epoch: 1, turnId: 't', now: now)
      ..open('a')
      ..orphans(epoch: 2)
      ..findSubmission(sessionId: 'a', submissionId: 'p1', principalId: 'owner')
      ..unfinishedCalls('p1')
      ..notesOf('p1')
      ..settle('p1', AdmissionOutcome.completed, now: now)
      ..lastOutcomeOf('a');
    store.sessions
      ..workspacesOf('default')
      ..withOpenAdmissions()
      ..childrenOf('a')
      ..findByKey('key-a');
    store.sessions.fork('a', newId: 'b', now: now);
    messages
      ..copy('a', 'b')
      ..rewind('a', second);
    store.sessions.reset('a', newId: 'c', now: now);
    admissions.moveQueued('a', 'c');
    store.deliveries
      ..arrivedIn('telegram', {'1', '2'}, after: now)
      ..sentAs('1', 'telegram', {'1', '2'})
      ..enqueue(
        const OutgoingMessage(
          target: DeliveryTarget(channel: 'telegram', chatId: '1'),
          text: 'x',
        ),
        id: 'd',
        now: now,
      )
      ..due(now)
      ..open
      ..pending
      ..nextAttemptAt
      ..finish('d', DeliveryStatus.sent, now: now);
    store.subagents
      ..open
      ..of('a')
      ..ofSession('a');
    store.attachments.referencedHashes;
    store.cron.toldRuns('job', limit: 10);
    store.sessions.delete('a');
    store.prune(now);

    final plans = store.queryPlans;
    expect(plans.length, greaterThan(50));
    final slow = {
      for (final MapEntry(key: sql, value: steps) in plans.entries)
        if (steps.any(_readsAll)) sql: steps,
    };
    expect(slow, isEmpty);
    // Silent runs are many, and nobody has to read them for the others.
    expect(
      plans.entries
          .singleWhere((e) => e.key.contains('told = 1 ORDER BY scheduled'))
          .value,
      contains(contains('cron_runs_told (job_id=?')),
    );
    // The end of a turn reads its rows, not those of the whole conversation.
    expect(
      plans.entries
          .singleWhere((e) => e.key.contains('turn_id = ? ORDER'))
          .value,
      [contains('messages_turn (session_id=? AND turn_id=?)')],
    );
  });
}

/// An alias hides the name of the table, but not that there is no index.
bool _readsAll(String step) =>
    step.startsWith('SCAN ') &&
    !step.contains(' USING ') &&
    !step.contains('VIRTUAL TABLE') &&
    (_growing.contains(step.split(' ')[1]) || step.split(' ')[1].length <= 2);
