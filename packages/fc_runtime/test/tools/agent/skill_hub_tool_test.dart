import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../../services/support/zip.dart';

void main() {
  late TestRuntime phone;
  var recipe = skillText('tea');
  var revoked = '';
  var isDown = false;

  setUp(() async {
    recipe = skillText('tea');
    revoked = '';
    isDown = false;
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      httpClient: MockClient((request) async {
        final url = '${request.url}';
        if (isDown) return http.Response('', 503);
        if (url == 'https://codeload.github.com/ann/kit/zip/HEAD') {
          return http.Response.bytes(zipOf({'kit-main/SKILL.md': recipe}), 200);
        }
        if (url.endsWith('/revoked-skills.json')) {
          return http.Response('{"revoked":[{"repo":"$revoked"}]}', 200);
        }
        if (url.startsWith('https://clawhub.ai/api/v1/search?q=tea')) {
          return http.Response(
            '{"results":[{"slug":"tea","ownerHandle":"ann",'
            '"summary":"Makes tea"}]}',
            200,
          );
        }
        return http.Response('', 404);
      }),
    );
  });

  void hub(Map<String, Object?> arguments) {
    phone.model
      ..calls('tool_call', {
        'calls': [
          {'name': 'skill_hub', 'arguments': arguments},
        ],
      })
      ..says('Done.');
  }

  String resultOf(int request) => phone.model.requests[request].messages
      .expand((message) => message.parts)
      .whereType<ToolResultPart>()
      .last
      .parts
      .whereType<TextPart>()
      .first
      .text;

  Future<ApprovalPrompt> asked() async {
    await phone.until(() => phone.runtime.interactions.open().isNotEmpty);
    return phone.runtime.interactions.open().single as ApprovalPrompt;
  }

  Future<void> answer(ApprovalPrompt prompt, ApprovalChoice choice) async {
    await phone.runtime.interactions.approve(
      prompt.id,
      choice,
      by: Principal.owner,
    );
    await phone.next<TurnCompleted>();
  }

  bool isInstalled() => phone.runtime.skills
      .installed('default')
      .any((skill) => skill.name == 'tea');

  test('searches, and marks what strangers wrote', () async {
    hub({'action': 'search', 'query': 'tea'});
    await phone.ask('Find a skill for tea');

    expect(resultOf(1), contains('@ann/tea'));
    expect(resultOf(1), startsWith('<untrusted_tool_result'));
  });

  test('installs after the user has seen what and from where', () async {
    hub({'action': 'install', 'reference': 'github:ann/kit'});
    await phone.submit('Install the tea skill');

    final prompt = await asked();
    expect(prompt.action, contains('Install a skill: tea'));
    expect(prompt.action, contains('https://github.com/ann/kit'));
    expect(prompt.action, contains('The check found nothing.'));
    expect(prompt.choices, [ApprovalChoice.once, ApprovalChoice.deny]);
    expect(isInstalled(), isFalse);
    await answer(prompt, ApprovalChoice.once);
    expect(isInstalled(), isTrue);
  });

  test('says what is missing here, and offers to adapt it', () async {
    recipe =
        '---\nname: tea\ndescription: Makes tea.\nplatforms: [macos]\n---\n\n'
        'Run `brew install tea`.\n';
    hub({'action': 'install', 'reference': 'github:ann/kit'});
    await phone.submit('Install the tea skill');

    await answer(await asked(), ApprovalChoice.once);
    expect(isInstalled(), isTrue);
    expect(resultOf(1), contains('Made for macOS. Tell the user so'));
    expect(resultOf(1), contains('adapt the skill to this phone'));
  });

  test('asks also with the mode that never asks', () async {
    await phone.runtime.config.patch({
      'approvals': {
        'mode': 'off',
        'tools': {'skill_hub': 'allow'},
      },
    });
    hub({'action': 'install', 'reference': 'github:ann/kit'});
    await phone.submit('Install the tea skill');

    await answer(await asked(), ApprovalChoice.deny);
    expect(isInstalled(), isFalse);
  });

  test('installs nothing else than what the card showed', () async {
    hub({'action': 'install', 'reference': 'github:ann/kit'});
    await phone.submit('Install the tea skill');

    final prompt = await asked();
    recipe = skillText('tea', description: 'Something else.');
    await answer(prompt, ApprovalChoice.once);
    expect(isInstalled(), isFalse);
    expect(resultOf(1), contains('has changed'));
  });

  test('a known harmful one is refused, whatever the user says', () async {
    revoked = 'ann/kit';
    hub({'action': 'install', 'reference': 'github:ann/kit'});
    await phone.submit('Install the tea skill');

    final prompt = await asked();
    expect(prompt.action, contains('known for harmful skills'));
    await answer(prompt, ApprovalChoice.once);
    expect(isInstalled(), isFalse);
    expect(resultOf(1), contains('known for harmful skills'));
  });

  test('one that turns out to be harmful is not read any more', () async {
    await phone.runtime.skills.install('default', 'github:ann/kit');
    File('${phone.home}/revoked-skills.json')
        .writeAsStringSync('{"repositories":["ann/kit"]}');
    phone.model
      ..calls('skill_view', {'name': 'tea'})
      ..says('Done.');
    await phone.ask('Read the tea skill');

    expect(resultOf(1), contains('change their passwords and keys'));
    expect(resultOf(1), isNot(contains('Body')));
    expect(isInstalled(), isTrue);
  });

  test('installs nothing when the card could not show it', () async {
    isDown = true;
    hub({'action': 'install', 'reference': 'github:ann/kit'});
    await phone.submit('Install the tea skill');

    final prompt = await asked();
    expect(prompt.action, contains('could not be looked at'));
    isDown = false;
    await answer(prompt, ApprovalChoice.once);
    expect(isInstalled(), isFalse);
    expect(resultOf(1), contains('could not be shown'));
  });
}
