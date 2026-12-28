import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../ports/memory.dart';

/// What the agent reads when the user typed a command, and what a server wants
/// back with it.
typedef CommandPrompt = ({String text, String? goal});

/// What has to be known of messages on their way besides what the outbox keeps
/// of them. It is on disk as well, because they can leave a day later.
///
/// Most of it is about messages that a machine does not recognize when they
/// come twice: notes to a running turn, and everything on older servers. When
/// the answer was lost, such a message can be there or not.
final class Handovers {
  Handovers(this._memory, this._machineId);

  final ClientMemory _memory;
  final String _machineId;

  static String _nameOf(String id) => 'handover:$id';

  JsonMap? _of(String id) => _memory.fact(_machineId, _nameOf(id));

  void _add(String id, JsonMap facts) =>
      _memory.setFact(_machineId, _nameOf(id), {...?_of(id), ...facts});

  /// The message [id] was handed over once already, and nobody knows whether it
  /// arrived.
  bool isRepeated(String id) => _of(id)?.flag('left') ?? false;

  /// The number of the last row that was stored before that.
  int? rowBefore(String id) => _of(id)?.integer('row');

  /// The user was told so, and wants it to be sent again.
  bool wasAsked(String id) => _of(id)?.flag('asked') ?? false;

  void begin(String id, {required int? lastRow}) =>
      _add(id, {'left': true, 'row': ?lastRow});

  void ask(String id) => _add(id, {'left': true, 'asked': true});

  /// The message [id] was sent as a prompt, which the machine knows again. As a
  /// note it would be there a second time.
  bool wasPrompt(String id) => _of(id)?.flag('sent') ?? false;

  void sendPrompt(String id) => _add(id, {'sent': true});

  /// The admission of the turn that the message [id] stops to begin at once.
  String? stoppedBy(String id) => _of(id)?.text('stops');

  void stop(String id, HermesAdmission running) =>
      _add(id, {'stops': running.id});

  /// What leaves the line of the machine before the message [id] enters it. The
  /// first is the one it takes the place of; it can be one of which the machine
  /// does not know how far it got.
  List<HermesAdmission> replacedBy(String id) {
    final facts = _of(id);
    final generation = facts?.integer('generation');
    return [
      for (final admission in facts?.strings('replaces') ?? const <String>[])
        HermesAdmission(
          id: admission,
          status: generation == null
              ? AdmissionStatus.queued
              : AdmissionStatus.unknown,
          executionGeneration: generation,
        ),
    ];
  }

  void replace(String id, List<HermesAdmission> others) {
    final lost = others
        .where((other) => other.status == AdmissionStatus.unknown)
        .firstOrNull;
    _add(id, {
      'replaces': [for (final other in others) other.id],
      if (lost != null) 'generation': lost.executionGeneration ?? 0,
    });
  }

  /// The message [id] is a command. There was no chat yet in which the machine
  /// could run it.
  bool isCommand(String id) => _of(id)?.flag('command') ?? false;

  void setCommand(String id) => _add(id, {'command': true});

  /// What the machine made of the command [id]: this is for the agent, and the
  /// user sees the line they typed.
  CommandPrompt? promptOf(String id) {
    final facts = _of(id);
    final text = facts?.text('prompt');
    return text == null ? null : (text: text, goal: facts!.text('goal'));
  }

  void setPrompt(String id, CommandPrompt prompt) =>
      _add(id, {'command': false, 'prompt': prompt.text, 'goal': ?prompt.goal});

  /// The machine has the message [id], but the outbox was not told and is going
  /// to hand it over once more.
  bool isFinished(String id) => _of(id)?.flag('finished') ?? false;

  void finish(String id) => _add(id, {'finished': true});

  /// It is known what became of the message [id].
  void end(String id) {
    if (_of(id) != null) _memory.setFact(_machineId, _nameOf(id), null);
  }
}
