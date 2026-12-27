import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/server/route_table.dart';
import 'package:test/test.dart';

void main() {
  late RouteTable routes;

  void add(String method, String pattern) =>
      routes.add(method, pattern, (_, _) => HttpReply(200));

  String find(String method, String path) =>
      switch (routes.find(method, Uri(path: path).pathSegments)) {
        RouteFound(:final pattern, :final args) =>
          args.isEmpty ? pattern : '$pattern $args',
        MethodNotAllowed(:final allowed) => 'not allowed: $allowed',
        RouteMissing() => 'missing',
      };

  setUp(() => routes = RouteTable());

  test('fills in the placeholders, decoded', () {
    add('GET', '/api/sessions/{id}/messages/{message}');
    expect(
      find('GET', '/api/sessions/a%2Fb/messages/7'),
      '/api/sessions/{id}/messages/{message} {id: a/b, message: 7}',
    );
    expect(find('GET', '/api/sessions/a/messages'), 'missing');
    expect(find('GET', '/api/sessions/a/messages/7/x'), 'missing');
  });

  test('prefers a literal, whatever the order', () {
    add('GET', '/api/sessions/{id}');
    add('GET', '/api/sessions/search');
    expect(find('GET', '/api/sessions/search'), '/api/sessions/search');
    expect(find('GET', '/api/sessions/x'), '/api/sessions/{id} {id: x}');
  });

  test('goes back to the placeholder when the literal leads nowhere', () {
    add('GET', '/a/{x}/end');
    add('GET', '/a/b/other');
    expect(find('GET', '/a/b/end'), '/a/{x}/end {x: b}');
  });

  test('a rest placeholder takes what is left', () {
    add('GET', '/p/{profile}/{path...}');
    expect(
      find('GET', '/p/main/v1/runs/3'),
      '/p/{profile}/{path...} {profile: main, path: v1/runs/3}',
    );
  });

  test('tells a wrong method from a wrong path', () {
    add('GET', '/x');
    add('POST', '/x');
    expect(find('DELETE', '/x'), 'not allowed: {GET, POST}');
    expect(find('HEAD', '/x'), '/x');
    expect(find('GET', '/y'), 'missing');
  });

  test('the root is a path of its own', () {
    add('GET', '/');
    expect(find('GET', '/'), '/');
  });

  test('does not match an empty segment', () {
    add('GET', '/api/{id}');
    expect(find('GET', '/api/'), 'missing');
  });

  test('refuses to register a route twice', () {
    add('GET', '/x/{a}');
    expect(() => add('GET', '/x/{b}'), throwsStateError);
  });
}
