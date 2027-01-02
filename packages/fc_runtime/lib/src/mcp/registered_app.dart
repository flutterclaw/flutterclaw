import 'package:meta/meta.dart';

/// How this app is known to a service that does not let apps introduce
/// themselves: whoever builds the app has registered it there by hand, see
/// docs/release.md.
///
/// There is no secret, because everybody who has the app could read it.
@immutable
final class RegisteredApp {
  const RegisteredApp({
    this.id = '',
    required this.scope,
    this.usesCode = false,
    this.ports = const [0],
    this.parameters = const {},
  });

  /// What the service calls this app. Empty when it is not registered there.
  final String id;

  /// What is asked for. At a service to which the browser goes and comes back it
  /// is never more, because more than was chosen when the app was registered
  /// would be refused.
  final String scope;

  /// The user types a code on the page of the service instead of being sent back
  /// to this phone (RFC 8628). Some want a secret for anything else.
  final bool usesCode;

  /// Where the browser may come back to, in the order in which they are tried.
  /// Services that compare the whole address know only these.
  final List<int> ports;

  /// What else the page has to be told.
  final Map<String, String> parameters;

  RegisteredApp withId(String id) => RegisteredApp(
    id: id,
    scope: scope,
    usesCode: usesCode,
    ports: ports,
    parameters: parameters,
  );
}
