import 'dart:ui' show Brightness, Color;

import 'package:fc_client/fc_client.dart'
    show AgentSummary, Fleet, Routine, RunEvery, phoneMachineId;
import 'package:fc_design/fc_design.dart' show FcTone;
import 'package:fc_native/fc_native.dart';

import '../../app/start_chat.dart';
import '../../app/state/preferences.dart';
import '../../host/notices/agent_faces.dart';
import '../../host/work/standby.dart' show Standby;
import '../../words/words.dart';
import '../launch/agent_finder.dart';

/// Everything the system shows for the app while it is not open.
typedef Shown = ({
  NativeWidgetState widget,
  Standby? standby,
  List<NativeShortcut> shortcuts,
  List<NativeAgentEntry> agents,
  List<NativeRoutineEntry> routines,
});

/// Writes what the home screen, the share sheet and the assistant of the phone
/// show, out of what the app knows at this moment.
final class SurfaceMaker {
  const SurfaceMaker({
    required this._fleet,
    required this._preferences,
    required this._faces,
    required this._showsContent,
    required this._canAnswer,
    required this._words,
    required this._now,
  });

  /// The menu of an app icon has room for a few, the share sheet for more.
  static const int _agentsInMenu = 3;
  static const int _agentsInAll = 8;
  static const int _routinesInAll = 50;

  /// What an agent does more often than that is nothing to look forward to.
  static const Duration _often = Duration(hours: 1);

  final Fleet _fleet;
  final Preferences _preferences;
  final AgentFaces _faces;

  /// Whether the system may show what is in the app.
  final bool Function() _showsContent;

  /// Whether this phone has an account with which its agents can think.
  final bool Function() _canAnswer;
  final Words Function() _words;
  final DateTime Function() _now;

  /// [waiting] is how many things need an answer. Null before there is any
  /// agent: what was shown before stays then, because the app has only just
  /// started.
  Shown? make({required int waiting}) {
    final agents = _agents();
    if (agents.isEmpty) return null;
    final routines = _routines();
    return (
      widget: _widget(agents.first, routines, waiting),
      standby: _standby(agents, routines),
      shortcuts: _shortcuts(agents),
      agents: [for (final agent in agents) _entry(agent)],
      routines: [
        for (final routine in routines.take(_routinesInAll))
          NativeRoutineEntry(
            id: '${routine.machineId}/${routine.id}',
            name: routine.name,
            agentId: '${routine.machineId}/${routine.agentId}',
          ),
      ],
    );
  }

  /// The one who answers when nobody is chosen comes first.
  List<AgentSummary> _agents() {
    final usual = usualAgentOf(_preferences, _fleet);
    return [
      ?usual,
      for (final machine in _fleet.machines.value)
        for (final agent in machine.agents.all.value)
          if (agent.id != usual?.id || agent.machineId != usual?.machineId)
            agent,
    ];
  }

  /// The next one first; those without a time last.
  List<Routine> _routines() {
    final last = DateTime.utc(9999);
    return [
      for (final machine in _fleet.machines.value)
        for (final routine in machine.routines?.all.value ?? const <Routine>[])
          if (routine.isEnabled && !routine.isDone) routine,
    ]..sort((a, b) => (a.nextRunAt ?? last).compareTo(b.nextRunAt ?? last));
  }

  AgentFace _faceOf(AgentSummary agent) =>
      _faces.of(agent.machineId, agent.id, name: agent.name);

  NativeWidgetState _widget(
    AgentSummary agent,
    List<Routine> routines,
    int waiting,
  ) {
    final words = _words();
    final face = _faceOf(agent);
    final next = _showsContent() ? routines.firstOrNull : null;
    final nextAt = next?.nextRunAt;
    return NativeWidgetState(
      title: face.name,
      line: waiting > 0 ? words.bootWaiting(waiting) : words.bootQuiet,
      waiting: waiting,
      nextRoutine: nextAt == null ? null : next?.name,
      nextRoutineAtMillis: nextAt?.millisecondsSinceEpoch,
      askLabel: words.bootAsk,
      talkLabel: words.bootTalk,
      orbColors: face.orb,
      accent: _tint((brightness) => face.hue.colors(brightness).solid),
      attention: _tint((brightness) => FcTone.needsYou.colors(brightness).ink),
    );
  }

  /// The usual agent if it lives here, or the first that does: those of other
  /// machines do not need this phone to answer.
  Standby? _standby(List<AgentSummary> agents, List<Routine> routines) {
    final agent = agents
        .where((agent) => agent.machineId == phoneMachineId)
        .firstOrNull;
    if (agent == null) return null;
    final face = _faceOf(agent);
    final next = _showsContent()
        ? routines.where(_isWorthTelling).firstOrNull
        : null;
    return (
      agentId: phoneNameOf(agent),
      name: face.name,
      hue: face.hue,
      next: next == null ? null : (name: next.name, at: next.nextRunAt!),
      canAnswer: _canAnswer(),
    );
  }

  bool _isWorthTelling(Routine routine) {
    final next = routine.nextRunAt;
    if (next == null || routine.machineId != phoneMachineId) return false;
    if (!next.isAfter(_now())) return false;
    if (routine.timing case RunEvery(:final interval) when interval < _often) {
      return false;
    }
    final last = routine.lastRunAt;
    return last == null || next.difference(last) >= _often;
  }

  static NativeTint _tint(Color Function(Brightness brightness) color) =>
      NativeTint(
        light: color(Brightness.light).toARGB32(),
        dark: color(Brightness.dark).toARGB32(),
      );

  List<NativeShortcut> _shortcuts(List<AgentSummary> agents) {
    final words = _words();
    NativeShortcut chatWith(AgentSummary agent) => NativeShortcut(
      id: 'chat ${phoneNameOf(agent)}',
      label: _faceOf(agent).name,
      kind: NativeLaunchKind.chat,
      agentId: phoneNameOf(agent),
      orbColors: _faceOf(agent).orb,
    );
    return [
      for (final agent in agents.take(_agentsInMenu)) chatWith(agent),
      NativeShortcut(
        id: 'talk',
        label: words.bootTalk,
        kind: NativeLaunchKind.talk,
        agentId: phoneNameOf(agents.first),
      ),
      for (final agent in agents.take(_agentsInAll).skip(_agentsInMenu))
        chatWith(agent),
    ];
  }

  NativeAgentEntry _entry(AgentSummary agent) {
    final machines = _fleet.machines.value;
    final face = _faceOf(agent);
    return NativeAgentEntry(
      id: phoneNameOf(agent),
      name: face.name,
      subtitle: machines.length < 2
          ? null
          : _faces.machineName(agent.machineId, _words()) ??
                _words().appThisPhone,
      orbColors: face.orb,
    );
  }
}
