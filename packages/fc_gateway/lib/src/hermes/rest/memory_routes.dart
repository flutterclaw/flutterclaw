import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';

/// Hermes' names of the two memory files.
const Map<String, AgentDocument> _files = {
  'memory': AgentDocument.memory,
  'user': AgentDocument.user,
};

/// `/api/memory`: what the agent remembers. The phone has Hermes' built-in
/// memory and no plugged-in providers.
void addMemoryRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/memory', (request, _) async {
      final agent = rest.agentOfRequest(request);
      return HttpReply.json({
        'active': '',
        'providers': <Object?>[],
        'builtin_files': {
          for (final MapEntry(:key, :value) in _files.entries)
            key: utf8
                .encode(await rest.runtime.agents.readDocument(agent.id, value))
                .length,
        },
        'pending_count': 0,
      });
    })
    ..admin('PUT', '/api/memory/provider', (request, _) async {
      final body = await RestBody.read(request);
      final provider = body.requireString('provider').trim().toLowerCase();
      if (provider != '' && provider != 'builtin') {
        throw RestError.badRequest(
          "Memory provider '$provider' is not available on a phone.",
        );
      }
      return HttpReply.json(const {'ok': true, 'active': ''});
    })
    ..admin('POST', '/api/memory/reset', (request, _) async {
      final body = await RestBody.read(request);
      final target = (body.string('target') ?? 'all').trim().toLowerCase();
      if (target != 'all' && !_files.containsKey(target)) {
        throw const RestError.badRequest('target must be all, memory, or user');
      }
      final agent = rest.agentOfRequest(request);
      final deleted = <String>[];
      for (final MapEntry(:key, :value) in _files.entries) {
        if (target != 'all' && target != key) continue;
        final text = await rest.runtime.agents.readDocument(agent.id, value);
        if (text.isEmpty) continue;
        await rest.runtime.memory.replaceAll(agent.id, value, const []);
        deleted.add(value.fileName);
      }
      return HttpReply.json({'ok': true, 'deleted': deleted});
    });
}
