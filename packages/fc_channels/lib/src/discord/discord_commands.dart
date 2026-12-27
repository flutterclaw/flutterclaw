import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'discord_api.dart';

final _log = Logger('fc.channels.discord');

const _storageKey = 'discord_commands';
const _maxCommands = 100;

final _disallowed = RegExp(r'[^-_\p{L}\p{N}]', unicode: true);

/// The name under which Discord accepts a command: at most 32 lowercase
/// letters, digits, hyphens and underscores.
String discordCommandName(String name) {
  final clean = name.toLowerCase().replaceAll(_disallowed, '-');
  return String.fromCharCodes(clean.runes.take(32));
}

/// Body of the global bulk overwrite.
List<JsonMap> discordCommandPayload(List<CommandInfo> commands) {
  final byName = <String, JsonMap>{};
  for (final command in commands) {
    final name = discordCommandName(command.name);
    if (name.isEmpty || byName.length == _maxCommands) continue;
    final description = command.description.trim();
    byName.putIfAbsent(
      name,
      () => {
        'name': name,
        'type': 1,
        'description': _cut(description.isEmpty ? name : description),
        if (command.arguments.isNotEmpty)
          'options': [
            {
              'type': 3,
              'name': 'arguments',
              'description': _cut(command.arguments),
              'required': false,
            },
          ],
      },
    );
  }
  return [...byName.values];
}

String _cut(String text) => String.fromCharCodes(text.runes.take(100));

/// Registers the commands of [link] when they differ from what was registered
/// before. A failure is logged and tried again on the next connection, because
/// the bot works without the menu.
Future<void> syncDiscordCommands(
  DiscordApi api,
  ChannelLink link,
  String applicationId,
  CancelToken cancel,
) async {
  final payload = discordCommandPayload(link.commands);
  final fingerprint = '$applicationId:${_hash(canonicalJson(payload))}';
  if (link.recall(_storageKey) == fingerprint) return;
  try {
    final reply = await api.call(
      'PUT',
      ['applications', applicationId, 'commands'],
      json: payload,
      cancel: cancel,
    );
    if (reply.isOk) {
      link.remember(_storageKey, fingerprint);
    } else {
      _log.warning('Commands not registered: HTTP ${reply.status}');
    }
  } on ServiceUnreachable catch (error) {
    _log.warning('Commands not registered: ${error.reason}');
  } on DiscordRateLimited catch (error) {
    _log.warning('Commands not registered: $error');
  }
}

/// FNV-1a, to notice a change without keeping the whole list.
String _hash(String text) {
  var hash = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16);
}
