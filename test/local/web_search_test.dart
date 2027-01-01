import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolResult, WebSecrets;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/node/web_search.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// A SearXNG that finds [results] for everything.
Future<Uri> _searxng({required int results}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) {
    request.response
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode({
          'results': [
            for (var i = 0; i < results; i++)
              {'title': 'Hit $i', 'url': 'https://example.com/$i'},
          ],
        }),
      );
    unawaited(request.response.close());
  });
  return Uri.parse('http://127.0.0.1:${server.port}');
}

void main() {
  test('the keys are where the tool looks for them', () {
    expect(NodeWebSearch.secretNames, {
      SearchService.brave: WebSecrets.brave,
      SearchService.tavily: WebSecrets.tavily,
    });
  });

  test('a service that another one had to stand in for does not work', () {
    const results = {
      'results': [<String, Object?>{}],
    };
    expect(
      NodeWebSearch.resultsIn(const ToolResult(text: '1. A', data: results)),
      1,
    );
    expect(
      () => NodeWebSearch.resultsIn(
        const ToolResult(
          text: '1. A',
          data: {...results, 'problem': 'limitReached'},
        ),
      ),
      throwsA(
        isA<Trouble>().having(
          (trouble) => trouble.reason,
          'reason',
          'limitReached',
        ),
      ),
    );
  });

  test('keys, the choice and the server outlive the app', () async {
    final test = await TestPhone.start();
    var web = test.now.webSearch;
    expect(web.state.value.answering, SearchService.duckDuckGo);
    await web.setKey(SearchService.brave, ' brave-secret ');
    expect(web.state.value.withKey, {SearchService.brave});
    expect(web.state.value.answering, SearchService.brave);

    final chosen = next(
      web.state,
      (state) => state.chosen == SearchService.tavily,
    );
    await web.choose(SearchService.tavily);
    expect((await chosen).answering, isNull, reason: 'it has no key');

    await test.reopen();
    web = test.now.webSearch;
    final again = await next(
      web.state,
      (state) => state.chosen == SearchService.tavily,
    );
    expect(again.withKey, {SearchService.brave});
    final keychain = File('${test.root.path}/keychain');
    expect(keychain.readAsStringSync(), contains('"brave-secret"'));
    await web.removeKey(SearchService.brave);
    expect(web.state.value.withKey, isEmpty);
    expect(keychain.readAsStringSync(), isNot(contains('brave-secret')));
  });

  test('can be tried while the default agent has the web turned off', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final web = phone.webSearch;
    final server = await _searxng(results: 2);
    final isSet = next(web.state, (state) => state.server == server);
    await web.setServer(server);
    await isSet;
    await phone.agents.create(const AgentDraft(name: 'Ada'));
    await phone.there(_noWebForDefault);
    expect(await web.tryOut('weather'), 2);
  });

  test('is tried out the way an agent searches', () async {
    final test = await TestPhone.start();
    final web = test.now.webSearch;
    final server = await _searxng(results: 3);
    final isSet = next(web.state, (state) => state.server == server);
    await web.setServer(server);
    expect((await isSet).answering, SearchService.ownServer);
    expect(await web.tryOut('weather'), 3);

    await web.choose(SearchService.brave);
    await expectLater(
      web.tryOut('weather'),
      throwsA(
        isA<Trouble>().having(
          (trouble) => trouble.reason,
          'reason',
          SearchProblem.keyMissing.name,
        ),
      ),
    );
  });
}

Future<void> _noWebForDefault(LocalNode node) async {
  final agents = node.runtime.agents;
  await agents.save(agents.defaultAgent.copyWith(disabledToolsets: {'web'}));
}
