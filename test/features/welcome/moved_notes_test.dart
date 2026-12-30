import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/place.dart';
import 'package:flutterclaw/app/parts/moved_notes.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/generated/words_en.dart';

List<MovedNote> _notes(
  List<MigrationNotice> notices, {
  bool canControlScreen = true,
}) => movedNotes(
  notices,
  WordsEn(),
  (kind, id) => '<$id>',
  canControlScreen: canControlScreen,
);

MigrationNotice _notice(
  MigrationNoticeKind kind, [
  Map<String, Object> values = const {},
]) => MigrationNotice(kind, values);

void main() {
  test('every kind has words, but for what nobody has to know', () {
    for (final kind in MigrationNoticeKind.values) {
      final notes = _notes([_notice(kind)]);
      if (kind == MigrationNoticeKind.toolRuleDropped) {
        expect(notes, isEmpty);
        continue;
      }
      expect(notes, hasLength(1), reason: kind.name);
      expect(notes.single.title, isNotEmpty);
      expect(notes.single.text, isNotEmpty);
    }
  });

  test('what the user can put right leads there', () {
    final notes = _notes([
      _notice(MigrationNoticeKind.secretMissing, {
        'kind': 'search',
        'name': 'brave',
      }),
      _notice(MigrationNoticeKind.searchServiceUnsupported, {
        'service': 'perplexity',
      }),
      _notice(MigrationNoticeKind.modelUnknown),
    ]);
    expect(notes.map((note) => note.settings.single), const [
      WebSearchSpot(),
      WebSearchSpot(),
      AccountsSpot(),
    ]);
  });

  test(
    'an address without encryption is said with the name of what has it',
    () {
      final [account, service] = _notes([
        _notice(MigrationNoticeKind.addressNotEncrypted, {
          'kind': 'provider',
          'name': 'rented',
        }),
        _notice(MigrationNoticeKind.addressNotEncrypted, {
          'kind': 'mcp',
          'name': 'notes',
        }),
      ]);
      expect(account.title, '<rented>');
      expect(service.title, 'notes');
      expect(account.text, startsWith('Its address is not encrypted'));
      expect(service.text, account.text);
      // It works, so there is nothing that an account could settle.
      expect(account.providerId, isNull);
      expect(account.settings, const [AccountSpot('rented')]);
      expect(service.settings, const [ServicesSpot(), ServiceSpot('notes')]);
    },
  );

  test('an account that is off says what is wrong with its address', () {
    final notes = _notes([
      for (final reason in ['password', 'query', 'noAddress', null])
        _notice(MigrationNoticeKind.providerOff, {
          'name': 'mine',
          'reason': ?reason,
        }),
    ]);
    expect({for (final note in notes) note.title}, {'<mine> is off'});
    expect(notes.map((note) => note.text), [
      startsWith('Leave the password out'),
      contains('“?”'),
      'That is not an address.',
      // From 2.0.0.
      startsWith('Its address is not encrypted'),
    ]);
    expect(notes.map((note) => note.settings), const [
      [AccountSpot('mine')],
      [AccountSpot('mine')],
      // There is no page for one without an address.
      [AccountsSpot()],
      [AccountSpot('mine')],
    ]);
  });

  test('a service that is off says why', () {
    final notes = _notes([
      for (final reason in ['headers', 'noAddress', 'address'])
        _notice(MigrationNoticeKind.mcpServerOff, {
          'server': 'notes',
          'reason': reason,
        }),
    ]);
    expect({for (final note in notes) note.title}, {'notes is off'});
    expect(notes.map((note) => note.text), [
      startsWith('One of its headers can’t be sent'),
      'That is not an address.',
      // From 2.0.0.
      startsWith('Its address is not encrypted'),
    ]);
    expect(notes.map((note) => note.settings), const [
      [ServicesSpot(), ServiceSpot('notes')],
      // It was not stored.
      [ServicesSpot()],
      [ServicesSpot(), ServiceSpot('notes')],
    ]);
  });

  test('apps are named only where a routine can operate them', () {
    final notice = _notice(MigrationNoticeKind.routinesMayGoOn);
    for (final can in [true, false]) {
      final note = _notes([notice], canControlScreen: can).single;
      expect(note.text, startsWith(WordsEn().welcomeNoteGoOnAbout));
      expect(note.text.contains(WordsEn().welcomeNoteGoOnApps), can);
    }
  });

  test('the same about several things is said once', () {
    final notes = _notes([
      for (var i = 0; i < 3; i++)
        _notice(MigrationNoticeKind.chatDamaged, {
          'session': 's$i',
          'lost': 2,
          'saved': 5,
        }),
      _notice(MigrationNoticeKind.routinePaused, {
        'job': 'a',
        'reason': 'schedule',
      }),
      _notice(MigrationNoticeKind.routinePaused, {
        'job': 'b',
        'reason': 'schedule',
      }),
      _notice(MigrationNoticeKind.routinePaused, {
        'job': 'c',
        'reason': 'missed',
      }),
    ]);
    expect(notes.map((note) => note.title), [
      '3 chats are not complete',
      '2 routines are paused',
      '1 routine is paused',
    ]);
    // One of them can be opened, and several are in the list of routines.
    expect(notes.map((note) => note.routineId), [null, null, 'c']);
    expect(notes[1].text, 'The schedule could not be read.');
    expect(
      notes[2].text,
      'The old version stopped while it was running, so it may be done already.',
    );
  });

  test('every reason why a routine is paused has its own words', () {
    final texts = {
      for (final issue in RoutineIssue.values)
        _notes([
          _notice(MigrationNoticeKind.routinePaused, {'reason': issue.name}),
        ]).single.text,
    };
    expect(texts, hasLength(RoutineIssue.values.length));
  });

  test('a heartbeat says whether it goes on', () {
    final notes = _notes([
      for (final isOn in [true, false])
        _notice(MigrationNoticeKind.heartbeatIsRoutine, {
          'job': 'job-$isOn',
          'agent': 'main',
          'isOn': isOn,
        }),
    ]);
    expect(notes.map((note) => note.routineId), ['job-true', 'job-false']);
    expect(notes.first.text, startsWith('It goes on'));
    expect(notes.last.text, startsWith('It is paused'));
  });

  test('what was left out is named, each with its reason', () {
    final notes = _notes([
      for (final reason in ['address', 'outside', 'condition'])
        _notice(MigrationNoticeKind.automationLeftOut, {
          'name': 'About $reason',
          'what': 'watcher',
          'reason': reason,
        }),
    ]);
    expect(notes.map((note) => note.title), [
      '“About address” is not among your routines',
      '“About outside” is not among your routines',
      '“About condition” is not among your routines',
    ]);
    expect({for (final note in notes) note.text}, hasLength(3));
  });

  test('numbers of several notices are added', () {
    final notes = _notes([
      _notice(MigrationNoticeKind.attachmentsDamaged, {'count': 2}),
      _notice(MigrationNoticeKind.attachmentsDamaged, {'count': 3}),
      _notice(MigrationNoticeKind.memoryOverLimit, {
        'agent': 'main',
        'document': 'memory',
        'count': 4,
      }),
      _notice(MigrationNoticeKind.memoryOverLimit, {
        'agent': 'main',
        'document': 'user',
        'count': 1,
      }),
    ]);
    expect(notes, hasLength(2));
    expect(notes.first.title, startsWith('5 pictures'));
    expect(notes.last.title, startsWith('<main> knew'));
    expect(notes.last.text, startsWith('5 memories'));
  });

  test('only the key of an account leads somewhere', () {
    final notes = _notes([
      _notice(MigrationNoticeKind.secretMissing, {
        'kind': 'provider',
        'name': 'openai',
      }),
      _notice(MigrationNoticeKind.secretMissing, {
        'kind': 'channel',
        'name': 'telegram',
      }),
      _notice(MigrationNoticeKind.secretMissing, {
        'kind': 'gateway',
        'name': 'gateway',
      }),
    ]);
    expect(notes.map((note) => note.providerId), ['openai', null]);
    expect(notes.last.title, '<telegram> needs its key again');
  });

  test('an email account without a password leads to its page', () {
    final [note, other] = _notes([
      _notice(MigrationNoticeKind.secretMissing, {
        'kind': 'email',
        'name': 'me@example.com',
      }),
      _notice(MigrationNoticeKind.mailAccountUnusable, {
        'account': 'odd@example.com',
      }),
    ]);
    expect(note.title, 'me@example.com needs its password');
    expect(note.settings, [const EmailSpot()]);
    expect(other.settings, [const EmailSpot()]);
  });

  test('what stayed behind says where it is or what to do', () {
    final notes = _notes([
      _notice(MigrationNoticeKind.actionCenterKept, {
        'agent': 'default',
        'count': 2,
        'file': 'action-center.md',
      }),
    ]);
    expect(
      notes.single.text,
      '2 entries are in action-center.md, in the files of <default>.',
    );
  });

  test('a place says what helps, or that nothing does here', () {
    MovedNote note({required bool canWatchPlaces}) => movedNotes(
      [
        _notice(MigrationNoticeKind.placeNeedsPermission, {'job': 'a'}),
      ],
      WordsEn(),
      (kind, id) => '<$id>',
      canWatchPlaces: canWatchPlaces,
    ).single;
    expect(note(canWatchPlaces: true).text, contains('allow the location'));
    expect(note(canWatchPlaces: false).text, contains('can’t notice places'));
  });

  test('who had Linux reads that it is gone, until it is installed', () {
    MovedNote? note(LinuxState linux, {bool isOldThere = true}) =>
        linuxNote(WordsEn(), isOldThere: isOldThere, linux: linux);
    const missing = LinuxMissing(downloadBytes: 9);
    expect(note(missing)?.title, 'Linux has to be installed again');
    expect(note(missing)?.settings, [const LinuxSpot()]);
    expect(note(missing, isOldThere: false), isNull);
    expect(note(const LinuxReady(version: 'Alpine 3')), isNull);
    expect(note(const LinuxUnsupported()), isNull);
  });
}
