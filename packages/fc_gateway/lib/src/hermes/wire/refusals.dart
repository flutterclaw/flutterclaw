import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Error codes of `hermes-gateway-v1`.
abstract final class HermesCode {
  /// A parameter the method does not know, on the methods older than the
  /// session authority.
  static const int badParams = 4000;

  /// The session authority says no. The message is the reason token.
  static const int refused = 4001;

  /// The database cannot be written. Clients try again.
  static const int storage = 5001;
}

/// A refusal in the form clients match on: [reason] is the message and is
/// repeated in `data.reason`.
///
/// [field] and [detail] say which check failed, [fields] every parameter at
/// fault, which is all that Hermes itself names; clients print them next to the
/// reason. They must not contain text of an exception.
RpcError refusal(
  String reason, {
  String? field,
  String? detail,
  List<String> fields = const [],
  JsonMap data = const {},
}) => RpcError(
  HermesCode.refused,
  reason,
  data: {
    'reason': reason,
    'field': ?_oneLine(field, 80),
    'detail': ?_oneLine(detail, 160),
    if (fields.isNotEmpty) 'fields': fields,
    ...data,
  },
);

/// What a client gets that uses a session it has not resumed. Hermes Desktop
/// answers exactly this by resuming the session and trying again.
RpcError notAttached() => refusal(
  'permission_denied',
  field: 'subscription',
  detail: 'resume required',
);

RpcError permissionDenied({String? field, String? detail}) =>
    refusal('permission_denied', field: field, detail: detail);

RpcError invalidParams({
  String? field,
  String? detail,
  List<String> fields = const [],
}) => refusal(
  'invalid_params',
  field: field,
  detail: detail,
  fields: fields.isEmpty ? [?field] : fields,
);

RpcError notFound({String? field, String? detail}) =>
    refusal('not_found', field: field, detail: detail);

/// A control of a turn that is not the last one of [session] any more. It names
/// the turn that is, so that a late Stop can be sent again without resuming.
/// [MethodTable.dispatch] leaves that out for clients that misread it.
RpcError staleTurn(SessionRecord session) => refusal(
  RefusalReason.staleGeneration.token,
  field: 'execution_generation',
  detail: 'the session is at execution generation ${session.generation}',
  data: {'execution_generation': session.generation},
);

/// "This server cannot do that". Clients hide the feature.
RpcError unknownMethod(String method) => RpcError(
  RpcError.methodNotFoundCode,
  'unknown method: ${_oneLine(method, 128) ?? ''}'
  ' — not available on this Hermes backend',
  data: const {'reason': 'unknown_method'},
);

/// The answer to a key that [method] does not know, on the methods older than
/// the session authority. Its text is what clients recognise as a difference
/// between versions.
RpcError unknownKey(String method, String key) {
  final message =
      'invalid params for $method: ${_oneLine(key, 128) ?? 'params'}: '
      'Extra inputs are not permitted — the client and the Hermes backend are '
      'out of sync (different versions); run `hermes update` and restart both';
  return badParams(message);
}

/// Any other bad parameter of those methods.
RpcError badParams(String message) => RpcError(
  HermesCode.badParams,
  message,
  data: {'reason': 'invalid_params', 'detail': ?_oneLine(message, 160)},
);

/// The wire form of a refusal of the runtime.
RpcError wireRefusal(RuntimeRefusal refused) =>
    refused.reason == RefusalReason.storageUnavailable
    ? RpcError(
        HermesCode.storage,
        refused.reason.token,
        data: {'reason': refused.reason.token, ...refused.data},
      )
    : refusal(
        refused.reason.token,
        field: refused.field,
        detail: refused.detail,
        fields: refused.fields,
        data: {
          'revision': ?refused.revision,
          'execution_generation': ?refused.generation,
          ...refused.data,
        },
      );

String? _oneLine(String? text, int limit) {
  if (text == null) return null;
  final line = text
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')
      .trim();
  if (line.isEmpty) return null;
  return line.length <= limit ? line : line.substring(0, limit);
}
