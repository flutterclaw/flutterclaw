import 'dart:async';

import 'package:fc_core/fc_core.dart';

import 'request.dart';

/// Answers a request. [args] holds the decoded values of the `{name}` parts of
/// the pattern.
typedef RouteHandler = FutureOr<HttpReply> Function(
  GatewayRequest request,
  Map<String, String> args,
);

/// The outcome of looking up a route.
sealed class RouteMatch {
  const RouteMatch();
}

final class RouteFound extends RouteMatch {
  const RouteFound(this.pattern, this.handler, this.args);

  /// Pattern that matched. Safe to log, unlike the path.
  final String pattern;
  final RouteHandler handler;
  final Map<String, String> args;
}

/// The path exists, with other methods.
final class MethodNotAllowed extends RouteMatch {
  const MethodNotAllowed(this.allowed);

  final Set<String> allowed;
}

final class RouteMissing extends RouteMatch {
  const RouteMissing();
}

/// Maps methods and path patterns to handlers.
///
/// A pattern is made of literal segments and `{name}` placeholders, each of
/// which matches one segment: `/api/sessions/{id}/messages`. A literal wins over
/// a placeholder, whatever the order of registration. `{name...}` at the end
/// takes the rest of the path.
final class RouteTable {
  final _Node _root = _Node();
  final List<String> _patterns = [];

  /// Every route as `METHOD /pattern`, in order of registration.
  List<String> get patterns => List.unmodifiable(_patterns);

  void get(String pattern, RouteHandler handler) =>
      add('GET', pattern, handler);
  void post(String pattern, RouteHandler handler) =>
      add('POST', pattern, handler);
  void put(String pattern, RouteHandler handler) =>
      add('PUT', pattern, handler);
  void patch(String pattern, RouteHandler handler) =>
      add('PATCH', pattern, handler);
  void delete(String pattern, RouteHandler handler) =>
      add('DELETE', pattern, handler);

  void add(String method, String pattern, RouteHandler handler) {
    var node = _root;
    for (final part in Uri(path: pattern).pathSegments) {
      if (part.startsWith('{') && part.endsWith('...}')) {
        node = node.rest ??= _Node();
      } else if (part.startsWith('{')) {
        node = node.any ??= _Node();
      } else {
        node = node.literals.putIfAbsent(part, _Node.new);
      }
    }
    final route = (
      pattern: pattern,
      names: [
        for (final part in Uri(path: pattern).pathSegments)
          if (part.startsWith('{'))
            part.substring(1, part.length - 1).replaceAll('...', ''),
      ],
      handler: handler,
    );
    if (node.routes.containsKey(method)) {
      throw StateError('$method $pattern is registered twice');
    }
    node.routes[method] = route;
    _patterns.add('$method $pattern');
  }

  RouteMatch find(String method, List<String> segments) {
    final values = <String>[];
    final node = _walk(_root, segments, 0, values);
    if (node == null) return const RouteMissing();
    // HEAD is answered like GET; the listener leaves the body out.
    final route =
        node.routes[method] ?? (method == 'HEAD' ? node.routes['GET'] : null);
    if (route == null) return MethodNotAllowed(node.routes.keys.toSet());
    return RouteFound(route.pattern, route.handler, {
      for (final (i, name) in route.names.indexed) name: values[i],
    });
  }

  _Node? _walk(_Node node, List<String> segments, int at, List<String> values) {
    if (at == segments.length) return node.routes.isEmpty ? null : node;
    final segment = segments[at];
    final literal = node.literals[segment];
    if (literal != null) {
      final found = _walk(literal, segments, at + 1, values);
      if (found != null) return found;
    }
    if (node.any case final any? when segment.isNotEmpty) {
      values.add(segment);
      final found = _walk(any, segments, at + 1, values);
      if (found != null) return found;
      values.removeLast();
    }
    if (node.rest case final rest?) {
      values.add(segments.sublist(at).join('/'));
      return rest;
    }
    return null;
  }
}

typedef _Route = ({String pattern, List<String> names, RouteHandler handler});

final class _Node {
  final Map<String, _Node> literals = {};
  _Node? any;
  _Node? rest;
  final Map<String, _Route> routes = {};
}
