import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../context.dart';
import '../hermes/sign_in_page.dart';
import '../server/request.dart';

/// What the reference serves over plain HTTP on the port of its WebSocket, as
/// far as it makes sense here: the probes and a page that says what this is.
///
/// Null is not answered here, so the listener replies 404. That includes
/// `/tools/invoke`: tools run through the WebSocket or not at all.
HttpReply? openClawHttp(GatewayContext context, GatewayRequest request) {
  final isRead = request.method == 'GET' || request.method == 'HEAD';
  switch (request.path) {
    case '/' || '' when isRead:
      return landingPage(
        texts: _landingTexts(request.header('accept-language')),
        deviceName: context.deviceName,
      );
    case '/health' || '/healthz':
      return isRead
          ? _probe(200, const {'ok': true, 'status': 'live'})
          : _notAllowed();
    case '/ready' || '/readyz':
      if (!isRead) return _notAllowed();
      return _readiness(context, isLocal: request.peer.isLoopback);
    default:
      return null;
  }
}

HttpReply _probe(int status, JsonMap body) => HttpReply.json(
  body,
  status: status,
  headers: {'cache-control': 'no-store', if (status == 503) 'retry-after': '1'},
);

HttpReply _notAllowed() => HttpReply.text(
  'Method Not Allowed',
  status: 405,
  headers: const {'allow': 'GET, HEAD'},
);

HttpReply _readiness(GatewayContext context, {required bool isLocal}) {
  final runtime = context.runtime;
  final ready = runtime.phase == RuntimePhase.ready;
  return _probe(ready ? 200 : 503, {
    'ready': ready,
    // The reference says why only to who is on the same machine.
    if (isLocal) ...{
      'coreReady': ready,
      'failing': ready ? const <String>[] : [runtime.phase.name],
      'uptimeMs': context.clock
          .now()
          .difference(runtime.identity.startedAt)
          .inMilliseconds,
    },
  });
}

PageTexts _landingTexts(String? language) {
  final base = PageTexts.forHeader(language);
  return PageTexts(
    language: base.language,
    title: base.title,
    instructions: base.instructions,
    waiting: base.waiting,
    approved: base.approved,
    denied: base.denied,
    expired: base.expired,
    landingTitle: base.landingTitle,
    landingText: base.language == 'es'
        ? 'En este teléfono vive un agente de FlutterClaw que habla el '
              'protocolo de OpenClaw. Para usarlo, agrega esta dirección en tu '
              'cliente de OpenClaw y aprueba el dispositivo en el teléfono.'
        : 'A FlutterClaw agent lives on this phone and speaks the OpenClaw '
              'protocol. To use it, add this address to your OpenClaw client '
              'and approve the device on the phone.',
  );
}
