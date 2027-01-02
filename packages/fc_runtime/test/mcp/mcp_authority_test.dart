import 'package:fc_runtime/src/mcp/sign_in/mcp_authority.dart';
import 'package:test/test.dart';

void main() {
  McpAuthority of(String issuer, {bool namesIssuer = true}) => McpAuthority(
    server: Uri.parse('https://service.test/mcp'),
    issuer: issuer,
    authorize: Uri.parse('https://service.test/authorize'),
    token: Uri.parse('https://service.test/token'),
    resource: null,
    namesIssuer: namesIssuer,
  );

  test('an answer comes from the issuer itself', () {
    final service = of('https://service.test/mcp');
    expect(service.isCalled('https://service.test/mcp'), isTrue);
    expect(service.isCalled('https://service.test/mcp/'), isTrue);
    expect(service.isCalled('https://service.test'), isFalse);
    expect(service.isCalled('https://evil.test/mcp'), isFalse);
    expect(service.isCalled(''), isFalse);
  });

  test('an answer without an issuer is fine where none was promised', () {
    const issuer = 'https://service.test';
    expect(of(issuer).isCalled(null), isFalse);
    expect(of(issuer, namesIssuer: false).isCalled(null), isTrue);
  });

  test('monday.com answers with its origin', () {
    final monday = of('https://auth.monday.com/mcp');
    expect(monday.isCalled('https://auth.monday.com'), isTrue);
    expect(monday.isCalled('https://auth.monday.com/mcp'), isTrue);
    expect(monday.isCalled('https://auth.monday.com/other'), isFalse);
    expect(monday.isCalled('https://monday.com'), isFalse);
    expect(monday.isCalled('http://auth.monday.com'), isFalse);
    expect(monday.isCalled(null), isFalse);
    // Only for this one issuer, and not for another at the same place.
    final other = of('https://auth.monday.com/other');
    expect(other.isCalled('https://auth.monday.com'), isFalse);
  });
}
