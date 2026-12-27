import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Ends a request with `{"detail": …}`, the way Hermes' web server does.
final class RestError implements Exception {
  const RestError(this.status, this.detail);

  const RestError.badRequest(String detail) : this(400, detail);

  const RestError.notFound(String detail) : this(404, detail);

  final int status;

  /// A string, or the list of problems of a 422 answer.
  final Object detail;

  HttpReply get reply => HttpReply.json({'detail': detail}, status: status);

  @override
  String toString() => 'RestError($status, $detail)';
}

/// One entry of the `detail` list of a 422 answer, in the shape of Pydantic.
RestError invalidInput(
  String type,
  List<Object> location,
  String message, {
  Object? input,
}) => RestError(422, [
  {'type': type, 'loc': location, 'msg': message, 'input': input},
]);

/// The HTTP status Hermes uses for a refusal of the session owner; everything
/// it does not name is a conflict.
int statusOfRefusal(RefusalReason reason) => switch (reason) {
  RefusalReason.permissionDenied || RefusalReason.profileMismatch => 403,
  RefusalReason.notFound => 404,
  RefusalReason.invalidParams => 400,
  RefusalReason.invalidProject => 422,
  RefusalReason.runtimeDraining || RefusalReason.storageUnavailable => 503,
  _ => 409,
};
