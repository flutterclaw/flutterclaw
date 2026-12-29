import 'dart:convert';
import 'dart:io';

/// A certificate that nobody but the tests trusts, for the names of the servers
/// they play. Its key protects nothing.
abstract final class TestCertificate {
  static SecurityContext server() => SecurityContext()
    ..useCertificateChainBytes(ascii.encode(_certificate))
    ..usePrivateKeyBytes(ascii.encode(_key));

  /// Trusts the certificate and nothing else.
  static SecurityContext client() =>
      SecurityContext()
        ..setTrustedCertificatesBytes(ascii.encode(_certificate));
}

const String _certificate = '''
-----BEGIN CERTIFICATE-----
MIICHzCCAcWgAwIBAgIUF/sH4QY9vsigWH1Du8JkBBPIvn4wCgYIKoZIzj0EAwIw
GzEZMBcGA1UEAwwQRmx1dHRlckNsYXcgdGVzdDAgFw0yNjEyMjkxMzU5MDFaGA8y
MTI2MTIwNTEzNTkwMVowGzEZMBcGA1UEAwwQRmx1dHRlckNsYXcgdGVzdDBZMBMG
ByqGSM49AgEGCCqGSM49AwEHA0IABIDjdVGycBT2xTmuiVFRlNmKNyRWi3vATpRw
a8jvtjmgJMbch1+8gIkv781xxVYa327tmAzisvvbD14CBCJp6+mjgeQwgeEwHQYD
VR0OBBYEFFbIHExtLaW+u0EVZC9MkB/gKU7eMB8GA1UdIwQYMBaAFFbIHExtLaW+
u0EVZC9MkB/gKU7eMA8GA1UdEwEB/wQFMAMBAf8wgY0GA1UdEQSBhTCBgoIJbG9j
YWxob3N0ggYqLnRlc3SCEG1haWwuZXhhbXBsZS5jb22CDSouZXhhbXBsZS5jb22C
CyouZ21haWwuY29tgg0qLm1haWwubWUuY29tghAqLm1haWwueWFob28uY29tggkq
LmdteC5uZXSCCSouMTYzLmNvbYIIKi5xcS5jb20wCgYIKoZIzj0EAwIDSAAwRQIh
AMjAHDBCzPG2I5iCTB9p4eYqqIiCmblLaN+NdjfWnaGQAiAcpkw734Xbq/MZ2xsv
ZXgTDaD9fA777tzMCQy3j9ixpA==
-----END CERTIFICATE-----
''';

const String _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgvxccuuYjcTIFvtvR
bSx1SLknw2o/8xLbEPRKrZs7om+hRANCAASA43VRsnAU9sU5rolRUZTZijckVot7
wE6UcGvI77Y5oCTG3IdfvICJL+/NccVWGt9u7ZgM4rL72w9eAgQiaevp
-----END PRIVATE KEY-----
''';
