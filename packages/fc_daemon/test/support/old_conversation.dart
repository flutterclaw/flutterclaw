import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

/// Version 1, whose data is in [old], called the conversation in [file] by the
/// [key]. Its first message came by way of [channelType].
void nameConversation(
  Directory old,
  String file,
  String key, {
  required String channelType,
}) {
  final directory = '${old.path}/workspace/sessions';
  final names = {
    'channelType': channelType,
    'chatId': key.startsWith('$channelType:')
        ? key.substring(channelType.length + 1)
        : 'default',
  };
  final transcript = File('$directory/$file.jsonl');
  final [header, ...messages] = transcript.readAsLinesSync();
  transcript.writeAsStringSync(
    [
      jsonEncode({
        ...tryDecodeJsonObject(header)!,
        ...names,
        'sessionKey': key,
      }),
      ...messages,
      '',
    ].join('\n'),
  );
  final list = File('$directory/sessions.json');
  final entries = tryDecodeJsonObject(list.readAsStringSync())!;
  list.writeAsStringSync(
    jsonEncode({
      for (final MapEntry(key: before, value: entry) in entries.entries)
        if (asJsonMap(entry)!['sessionId'] == file)
          key: {...asJsonMap(entry)!, ...names, 'key': key}
        else
          before: entry,
    }),
  );
}
