import 'refusal.dart';

/// Why a skill of somebody else was not installed or could not be looked for, so
/// that an app can say it in its own words.
enum SkillFault {
  /// The hub has found it to be harmful.
  harmful,

  /// The hub does not hand it out, such as before its review has ended.
  withheld,

  /// It is not there, or not any more.
  missing,

  /// What is there is no skill, is damaged or is not a single one.
  unusable,

  tooLarge,

  /// A skill of this name is installed that did not come from there.
  nameTaken,

  /// The server asked to wait.
  busy,

  /// The server could not be reached, or did not answer as it should.
  unreachable;

  static const String _key = 'skill_fault';
  static const String _waitKey = 'skill_retry_after';

  /// [detail] is a sentence for developers and agents. [wait] is how long the
  /// server wants to be left alone.
  RuntimeRefusal refusal(String detail, {Duration? wait}) => RuntimeRefusal(
    this == missing ? RefusalReason.notFound : RefusalReason.invalidParams,
    field: 'reference',
    fields: const ['reference'],
    detail: detail,
    data: {_key: name, _waitKey: ?wait?.inSeconds},
  );

  /// What [refusal] says about a skill, if it is about one.
  static ({SkillFault fault, Duration? wait})? of(RuntimeRefusal refusal) =>
      switch (values.asNameMap()[refusal.data[_key]]) {
        final fault? => (
          fault: fault,
          wait: switch (refusal.data[_waitKey]) {
            final int seconds => Duration(seconds: seconds),
            _ => null,
          },
        ),
        null => null,
      };
}
