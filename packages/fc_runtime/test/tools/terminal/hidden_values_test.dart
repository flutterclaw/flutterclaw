import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// What an agent reads with a command is what it saves later.
void main() {
  Future<String> read(String content) async {
    final phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(
        shell: FakeShell(
          (command, _) async =>
              ShellResult(output: utf8.encode(content), exitCode: 0),
        ),
      ),
    );
    final workspace = phone.runtime.agents.defaultAgent.workspace;
    File('$workspace/weather.py').writeAsStringSync(content);
    phone.model
      ..calls('terminal', {'command': 'cat weather.py'})
      ..says('I see it.');
    await phone.ask('Look at weather.py');
    return [
      for (final message in phone.model.requests.last.messages)
        for (final part in message.parts)
          if (part case ToolResultPart(parts: [TextPart(:final text), ...]))
            text,
    ].last;
  }

  test('a script that only names its key is read as it is', () async {
    const script =
        'import os, requests\n'
        "api_key = os.environ['WEATHER_API_KEY']\n"
        "url = f'https://api.example.com/v1?q=Madrid&key={api_key}'\n"
        'print(requests.get(url).text)';
    final seen = await read('$script\n');
    expect(seen, contains(script));
    expect(seen, isNot(contains('were hidden')));
  });

  test('a hidden value comes with the advice not to save it', () async {
    final seen = await read('PASSWORD=madeup4711\nCITY=Madrid\n');
    expect(seen, isNot(contains('madeup4711')));
    expect(seen, contains('PASSWORD=[redacted]\nCITY=Madrid'));
    expect(
      seen,
      contains('Do not write them into a file; change the file with patch'),
    );
  });
}
