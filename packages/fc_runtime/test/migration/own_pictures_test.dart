import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'accounts_phone.dart';

/// Version 1 made pictures with the server of the active model, without any
/// setting. Whether a server can is only known from its own list.
void main() {
  test('an own server that lists a model for pictures makes them after the '
      'update', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final asked = <String>[];
    server.listen((request) {
      asked.add(request.uri.path);
      final isList = request.uri.path == '/v1/models';
      request.response
        ..statusCode = isList ? 200 : 404
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            if (isList)
              'data': [
                {'id': 'big'},
                {'id': 'flux-dev'},
              ],
          }),
        )
        ..close();
    });

    final old = AccountsPhone();
    final address = 'http://127.0.0.1:${server.port}/v1';
    old.phone.legacy.config({
      'agents': {
        'defaults': {'model_name': 'Big'},
      },
      'provider_credentials': {
        'custom': old.account('custom', 'key-of-a-test', at: address),
      },
      'model_list': [old.model('Big', company: 'custom')],
    });
    expect(await old.phone.migrate(), isNotNull);

    final client = http.Client();
    addTearDown(client.close);
    Future<LocalRuntime> open() => LocalRuntime.open(
      home: old.phone.home,
      host: old.phone.host,
      llm: ({required providers, required credentials, required environment}) =>
          LlmRouter(
            providers: providers,
            credentials: credentials,
            environment: environment,
            http: client,
            cacheDirectory: '${old.phone.home}/cache',
          ),
      version: '2.0.0',
      httpClient: client,
      clock: old.phone.clock,
      random: Random(1),
    );
    bool isOffered(LocalRuntime runtime) => runtime.tools
        .toolsOf(runtime.agents.defaultAgent.id, by: Principal.owner)
        .any(
          (tool) =>
              tool.descriptor.name == 'image_generate' && tool.isAvailable,
        );

    final first = await open();
    if (!isOffered(first)) {
      await first.events
          .firstWhere((_) => isOffered(first))
          .timeout(const Duration(seconds: 20));
    }
    expect(first.models.providersFor(MediaTask.makeImages), [
      first.models.defaultModel!.provider,
    ]);
    await first.close(grace: Duration.zero);

    // Kept: the next start asks for nothing.
    asked.clear();
    final next = await open();
    expect(isOffered(next), isTrue);
    await next.close(grace: Duration.zero);
    expect(asked, isEmpty);
  });
}
