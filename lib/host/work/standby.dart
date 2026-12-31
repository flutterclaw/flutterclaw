import 'package:fc_design/fc_design.dart' show AgentHue;
import 'package:fc_native/fc_native.dart' show NativeServiceNotice, NativeTint;
import 'package:logging/logging.dart';

import '../../words/words.dart';
import '../notices/agent_faces.dart';

final Logger _log = Logger('host.standby');

/// Who answers while nobody looks at the app, and what they do next.
typedef Standby = ({
  /// As a launch names it, `machine/agent`.
  String agentId,
  String name,
  AgentHue hue,

  /// Null when nothing is planned, or when the user wants to keep that private.
  ({String name, DateTime at})? next,

  /// Whether there is an account with which the agent can think.
  bool canAnswer,
});

/// What the phone says about [standby] on its lock screen and among the
/// notifications, all day long. Above all it tells whether the app works, for
/// whichever agent is asked, so it names none. Then it says what comes.
///
/// Nothing corrects the words at midnight, see `When.lasting`. Without a
/// [standby] the app has only just started and does not know its agents yet.
NativeServiceNotice noticeOfStandby(Standby? standby, Words words, When when) {
  if (standby == null) {
    return NativeServiceNotice(
      title: words.noticeStandbyAll,
      text: words.noticeStandbyText,
      usesMicrophone: false,
    );
  }
  final next = _nextOf(standby, words, when);
  final about = standby.canAnswer
      ? words.noticeStandbyText
      : words.noticeStandbyNoAccount;
  return NativeServiceNotice(
    title: words.noticeStandbyAll,
    text: next ?? about,
    // The name of a routine can tell a stranger more than its owner likes.
    publicText: next == null ? null : about,
    usesMicrophone: false,
    isLasting: true,
    askLabel: standby.canAnswer ? words.bootAsk : null,
    talkLabel: standby.canAnswer ? words.bootTalk : null,
    agentId: standby.agentId,
    orbColors: orbOfStandby(standby),
    tint: tintOfStandby(standby),
  );
}

List<int> orbOfStandby(Standby standby) => _faceOf(standby).orb;

NativeTint tintOfStandby(Standby standby) {
  final tint = _faceOf(standby).tint;
  return NativeTint(light: tint.light, dark: tint.dark);
}

AgentFace _faceOf(Standby standby) =>
    AgentFace(id: standby.agentId, name: standby.name, hue: standby.hue);

String? _nextOf(Standby standby, Words words, When when) {
  final next = standby.next;
  if (next == null) return null;
  try {
    return words.noticeStandbyNext(next.name, when.within.lasting(next.at));
  } on Exception catch (error) {
    // The dates of the languages are not there yet, see `PhoneFormats`.
    _log.info('No time for the notice: ${error.runtimeType}');
    return null;
  }
}
