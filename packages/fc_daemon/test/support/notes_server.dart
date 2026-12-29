import 'dart:convert';
import 'dart:io';

/// A small MCP server that is a program: it speaks over its input and output,
/// as those do that people start with `npx` or `uvx`.
Future<void> main(List<String> arguments) async {
  stderr.writeln('Started with ${Platform.environment['NOTES_KEY']}');
  // The home is the only place that stays.
  final file = File('${Platform.environment['HOME']}/notes');
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final message = jsonDecode(line) as Map<String, Object?>;
    final id = message['id'];
    final params = message['params'] as Map<String, Object?>? ?? const {};
    void answer(Object result) => stdout.writeln(
      jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}),
    );
    switch (message['method']) {
      case 'initialize':
        answer({
          'protocolVersion': params['protocolVersion'],
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': 'notes', 'version': '1'},
        });
      case 'tools/list':
        answer({
          'tools': [
            {
              'name': 'keep',
              'description': 'Keeps a note and returns all of them.',
              'inputSchema': {
                'type': 'object',
                'properties': {
                  'text': {'type': 'string'},
                },
              },
            },
          ],
        });
      case 'tools/call':
        final given = params['arguments']! as Map<String, Object?>;
        if (given['text'] == 'crash') exit(3);
        file.writeAsStringSync('${given['text']}\n', mode: FileMode.append);
        answer({
          'content': [
            {'type': 'text', 'text': '${file.readAsStringSync()}pid $pid'},
          ],
        });
    }
  }
}
