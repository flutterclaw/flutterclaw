import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'rest_context.dart';
import 'rest_error.dart';

/// The pages of Desktop about keys, accounts and people who may write to a
/// messenger. All of these live in the app on the phone. The lists are empty,
/// so that the pages open, and a change says where to go.
void addCredentialRoutes(RestContext rest) {
  HttpReply refuse(_, _) => throw RestError(
    403,
    rest.runtime.say('Add AI providers and keys in FlutterClaw on the phone.'),
  );
  rest
    ..on('GET', '/api/env', (_, _) => HttpReply.json(const <String, Object?>{}))
    ..on('PUT', '/api/env', refuse)
    ..on('DELETE', '/api/env', refuse)
    ..on('POST', '/api/env/reveal', refuse)
    ..on('GET', '/api/providers/oauth', (_, _) {
      return HttpReply.json(const {'providers': <Object?>[]});
    })
    ..on('GET', '/api/providers/custom-endpoints', (_, _) {
      return HttpReply.json(const {'endpoints': <Object?>[]});
    })
    ..on('POST', '/api/providers/custom-endpoints', refuse)
    ..on('GET', '/api/pairing', (_, _) {
      return HttpReply.json(const {
        'pending': <Object?>[],
        'approved': <Object?>[],
      });
    });
}
