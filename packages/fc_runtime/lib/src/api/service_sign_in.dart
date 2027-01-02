import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'mcp_server.dart';
import 'refusal.dart';

/// A sign-in at a service that the user finishes in a browser on this phone.
@immutable
final class ServiceSignIn {
  const ServiceSignIn({
    required this.id,
    required this.server,
    required this.page,
    required this.expiresAt,
    this.code,
  });

  final String id;

  /// What is connected once it is done.
  final McpServer server;

  /// The page of the service to show.
  final Uri page;
  final DateTime expiresAt;

  /// What the user has to type in on [page], if anything. The browser does not
  /// come back then, and the sign-in goes on by itself.
  final String? code;
}

/// Why a sign-in at a service did not work.
enum SignInProblem {
  /// The service has no sign-in for apps. It may take a key instead.
  notOffered,

  /// The user said no on the page of the service, or gave up.
  declined,

  /// It took too long, or the service does not know it any more.
  ended,

  /// The service cannot be reached or has problems of its own.
  unreachable,

  /// The service does not accept this app or its request.
  refused;

  /// The problem that [refusal] tells about, or null when it is about something
  /// else.
  static SignInProblem? of(RuntimeRefusal refusal) =>
      values.asNameMap()[refusal.data.str(_key)];

  /// Whether the detail of [refusal] has words of the service, which count as
  /// text of others.
  static bool quotesService(RuntimeRefusal refusal) =>
      refusal.data[_quotes] == true;

  RuntimeRefusal refusal(String detail, {bool quotesService = false}) =>
      RuntimeRefusal(
        RefusalReason.invalidParams,
        field: 'sign_in',
        detail: detail,
        data: {_key: name, if (quotesService) _quotes: true},
      );

  static const String _key = 'sign_in_problem';
  static const String _quotes = 'quotes_service';
}
