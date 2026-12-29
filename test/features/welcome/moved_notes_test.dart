import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/moved_notes.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/generated/words_en.dart';

List<MovedNote> _notes(List<MigrationNotice> notices) =>
    movedNotes(notices, WordsEn(), (kind, id) => '<$id>');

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
    expect(notes[1].text, 'The schedule could not be read.');
    expect(notes[2].text, 'The date has passed.');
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

  test('what stayed behind says where it is or what to do', () {
    final notes = _notes([
      _notice(MigrationNoticeKind.actionCenterKept, {
        'agent': 'default',
        'count': 2,
        'file': 'action-center.md',
      }),
      _notice(MigrationNoticeKind.mcpServerOldTransport, {'server': 'Notes'}),
    ]);
    expect(
      notes.first.text,
      '2 entries are in action-center.md, in the files of <default>.',
    );
    expect(notes.last.title, 'Notes may not connect');
    expect(notes.last.settings, isNotEmpty);
  });

  test('a version without Linux says so', () {
    MovedNote? note({required bool isAndroid, required bool canControl}) =>
        editionNote(
          WordsEn(),
          isAndroid: isAndroid,
          canControlScreen: canControl,
        );
    expect(note(isAndroid: true, canControl: true), isNull);
    expect(
      note(isAndroid: true, canControl: false)?.text,
      contains('control other apps'),
    );
    expect(
      note(isAndroid: false, canControl: false)?.text,
      contains('commands'),
    );
  });
}
