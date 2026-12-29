import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../server/route_table.dart';
import 'api_call.dart';

/// Answers an authenticated call. An [Exception] it throws becomes the reply.
typedef ApiHandler = FutureOr<HttpReply> Function(ApiCall call);

/// One route of the API server.
typedef ApiRoute = ({ApiHandler handler, bool isPublic});

/// The routes of the API server, by method and pattern.
final class ApiRoutes {
  final RouteTable _table = RouteTable();
  final Map<String, ApiRoute> _routes = {};

  /// Every route as `METHOD /pattern`.
  List<String> get patterns => _table.patterns;

  /// Registers a route. A public one is answered without a key.
  void add(
    String method,
    String pattern,
    ApiHandler handler, {
    bool isPublic = false,
  }) {
    _table.add(method, pattern, (_, _) => HttpReply(500));
    _routes['$method $pattern'] = (handler: handler, isPublic: isPublic);
  }

  void get(String pattern, ApiHandler handler, {bool isPublic = false}) =>
      add('GET', pattern, handler, isPublic: isPublic);

  void post(String pattern, ApiHandler handler, {bool isPublic = false}) =>
      add('POST', pattern, handler, isPublic: isPublic);

  void patch(String pattern, ApiHandler handler) =>
      add('PATCH', pattern, handler);

  void delete(String pattern, ApiHandler handler) =>
      add('DELETE', pattern, handler);

  /// The route and the values of its placeholders, or the answer aiohttp gives
  /// when there is none.
  ({ApiRoute route, Map<String, String> args})? find(
    String method,
    List<String> segments,
  ) {
    switch (_table.find(method, segments)) {
      case RouteFound(:final pattern, :final args):
        final asked = method == 'HEAD' ? 'GET' : method;
        return (route: _routes['$asked $pattern']!, args: args);
      case MethodNotAllowed() || RouteMissing():
        return null;
    }
  }

  /// The plain text answer for a path without a route for [method].
  HttpReply miss(String method, List<String> segments) =>
      switch (_table.find(method, segments)) {
        MethodNotAllowed(:final allowed) => HttpReply.text(
          '405: Method Not Allowed',
          status: 405,
          headers: {'allow': (allowed.toList()..sort()).join(',')},
        ),
        _ => HttpReply.text('404: Not Found', status: 404),
      };
}
