import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/authenticator.dart';
import '../auth/client_store.dart';
import '../server/request.dart';
import 'auth/scopes.dart';
import 'encode/messages.dart';
import 'wire/errors.dart';
import 'wire/hub.dart';

/// Where the apps for iOS and Android load the files of a conversation from.
/// The history names them only.
const String mediaPath = '/__openclaw__/assistant-media';

/// How many messages are read at a time in the search for a file.
const int _page = 200;

/// Answers [mediaPath] with one file of one conversation.
///
/// The apps show the credential they connect with: an access key, or the token
/// of a device that was allowed to read.
Future<HttpReply> mediaReply(OpenClawHub hub, GatewayRequest request) async {
  if (!_mayRead(hub, request)) {
    await hub.context.auth.penalty(request.peer);
    return HttpReply.text(
      'Unauthorized',
      status: 401,
      headers: const {'www-authenticate': 'Bearer'},
    );
  }
  final part = _find(hub, request.query);
  if (part == null) return HttpReply.text('Not Found', status: 404);
  final etag = '"${part.blob.sha256}"';
  final headers = {
    'etag': etag,
    'cache-control': 'private, max-age=0, must-revalidate',
    'x-content-type-options': 'nosniff',
    // A page or a drawing with a script must not run as one of this address.
    'content-security-policy': "default-src 'none'; sandbox",
  };
  if (request.header('if-none-match') == etag) {
    return HttpReply(304, headers: headers);
  }
  return HttpReply.streaming(
    hub.context.runtime.media.open(part.blob),
    contentType: part.mimeType,
    headers: {
      ...headers,
      if (part.blob.bytes > 0) 'content-length': '${part.blob.bytes}',
    },
  );
}

bool _mayRead(OpenClawHub hub, GatewayRequest request) {
  final token = Authenticator.bearerOf(request);
  if (token == null) return false;
  final device = hub.context.clients.verify(
    token,
    purposes: const {TokenPurpose.operator},
    address: request.peer.address,
  );
  if (device != null) {
    final granted = device.client.device?.roles['operator'] ?? const [];
    return ScopeSet(granted).allows(Scope.read);
  }
  return hub.context.auth.ofToken(token, request.peer) is Authenticated;
}

MediaPart? _find(OpenClawHub hub, Map<String, String> query) {
  final source = query['source']?.trim();
  final key = query['sessionKey'];
  if (source == null || key == null || key.isEmpty) return null;
  final SessionRecord? session;
  try {
    session = hub.relay.book.target(key, agentId: query['agentId']).record;
  } on OpenClawError {
    return null;
  }
  if (session == null) return null;
  int? before;
  while (true) {
    final page = hub.context.runtime.sessions.messages(
      session.id,
      MessageQuery(beforeId: before, limit: _page),
    );
    for (final message in page.messages) {
      for (final part in message.media) {
        if (mediaUrl(part) == source) return part;
      }
    }
    if (page.messages.isEmpty || !page.hasMore) return null;
    before = page.messages.first.id;
  }
}
