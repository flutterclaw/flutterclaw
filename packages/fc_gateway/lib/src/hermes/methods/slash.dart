import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/media_paths.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';

/// Slash commands of a session.
///
/// They do not wait for each other, because `/stop` has to overtake a command
/// that takes long.
void addSlashMethods(MethodTable table) {
  table
    ..add(
      'slash.exec',
      family: MethodFamily.shared,
      required: {'session_id': Param.text, 'command': Param.text},
      optional: {'ask_owner': Param.text, 'attachments': Param.list},
      isOrdered: false,
      handler: (call) {
        // Only commands that start an agent of their own take files.
        if (call.has('attachments')) {
          throw refusal('unsupported_control', field: 'attachments');
        }
        return _run(call, _parse(call.text('command')));
      },
    )
    ..add(
      'command.dispatch',
      family: MethodFamily.shared,
      required: {'name': Param.text},
      optional: {'arg': Param.text, 'session_id': Param.text},
      isOrdered: false,
      handler: (call) {
        if (!call.has('session_id')) throw notFound();
        return _run(call, _named(call));
      },
    )
    ..add(
      'command.observe',
      required: {'session_id': Param.text, 'name': Param.text},
      optional: {'arg': Param.text},
      isOrdered: false,
      handler: _observe,
    );
}

typedef _Command = ({String name, String argument});

_Command _parse(String line) {
  final text = line.trim().replaceFirst(RegExp('^/+'), '');
  final space = text.indexOf(RegExp(r'\s'));
  final name = space < 0 ? text : text.substring(0, space);
  if (name.isEmpty) throw invalidParams();
  return (
    name: name,
    argument: space < 0 ? '' : text.substring(space + 1).trim(),
  );
}

_Command _named(HermesCall call) {
  final command = _parse(call.text('name'));
  if (command.argument.isNotEmpty) throw invalidParams();
  return (name: command.name, argument: call.optText('arg') ?? '');
}

Future<JsonMap> _run(HermesCall call, _Command command) async {
  final line = [
    '/${command.name}',
    if (command.argument.isNotEmpty) command.argument,
  ].join(' ');
  final outcome = await call.runtime.commands.run(
    call.session().id,
    line,
    by: call.principal,
  );
  return switch (outcome) {
    CommandReply(:final text) => {'type': 'exec', 'output': text},
    CommandSession(:final sessionId, :final text) => {
      'type': 'exec',
      'output': text.isEmpty
          ? call.runtime.say('The chat continues in `{id}`.', {'id': sessionId})
          : text,
    },
    // The client sends the prompt, with an id of its own.
    CommandPrompt() => {
      'type': 'send',
      'message': [
        outcome.text,
        for (final file in outcome.attachments)
          MediaPaths.reference(
            MediaPaths.ofAttachment(file),
            isImage: file.mimeType.startsWith('image/'),
          ),
      ].join('\n'),
      'display': outcome.display ?? line,
      'notice': ?outcome.notice,
    },
    CommandUnknown() => throw refusal('unsupported_command'),
  };
}

/// Clients report the commands they run themselves, for plugins that watch
/// them. There are none on the phone.
JsonMap _observe(HermesCall call) {
  final session = call.session();
  final name = _named(call).name.toLowerCase();
  final isKnown = call.runtime.commands
      .commandsFor(call.principal, agentId: session.agentId)
      .any((known) => known.name == name || known.aliases.contains(name));
  if (!isKnown) throw refusal('unsupported_command');
  return const {'queued': false};
}
