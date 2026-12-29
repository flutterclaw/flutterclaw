import 'package:fc_mail/fc_mail.dart';
import 'package:test/test.dart';

void main() {
  test('knows the service of an address', () {
    for (final (address, id) in const [
      ('me@gmail.com', 'gmail'),
      ('Me@GoogleMail.com', 'gmail'),
      ('me@me.com', 'icloud'),
      ('me@yahoo.fr', 'yahoo'),
      ('me@yahoo.com.br', 'yahoo'),
      ('me@yahoo.co.jp', 'yahoo-jp'),
      ('me@hotmail.co.uk', 'outlook'),
      ('me@gmx.de', 'gmx'),
      ('me@web.de', 'webde'),
      ('me@126.com', '126.com'),
      ('me@proton.me', 'proton'),
    ]) {
      expect(providerOf(address)?.id, id, reason: address);
    }
    expect(providerOf('me@example.com'), isNull);
    expect(providerOf('me@yahoo.evil.example.com'), isNull);
    expect(providerOf('me@notgmail.com'), isNull);
    expect(providerAt('imap.gmail.com')?.id, 'gmail');
    expect(providerAt('outlook.office365.com')?.id, 'outlook');
    expect(providerAt('mail.example.com'), isNull);
  });

  test('every service is complete, encrypted and named once', () {
    final domains = <String>{};
    for (final provider in knownProviders) {
      for (final domain in provider.domains) {
        expect(domains.add(domain), isTrue, reason: domain);
      }
      final takesPasswords = const {
        MailAccess.password,
        MailAccess.appPassword,
      }.contains(provider.access);
      expect(provider.imap != null, takesPasswords, reason: provider.id);
      expect(provider.smtp != null, takesPasswords, reason: provider.id);
      if (!takesPasswords) continue;
      expect(provider.imap!.port, 993);
      expect(
        provider.smtp!.startsPlain,
        provider.smtp!.port == 587,
        reason: provider.id,
      );
      expect(const {465, 587}, contains(provider.smtp!.port));
      if (provider.access == MailAccess.appPassword || provider.hasToAllow) {
        expect(provider.page, startsWith('https://'), reason: provider.id);
      }
    }
  });

  group('autoconfig', () {
    // The example of Mozilla's documentation, shortened.
    const xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<clientConfig version="1.1">
  <emailProvider id="example.com">
    <domain>example.com</domain>
    <incomingServer type="pop3">
      <hostname>pop.example.com</hostname><port>995</port>
      <socketType>SSL</socketType><username>%EMAILADDRESS%</username>
    </incomingServer>
    <incomingServer type="imap">
      <hostname>old.example.com</hostname>
      <port>143</port>
      <socketType>plain</socketType>
      <username>%EMAILADDRESS%</username>
    </incomingServer>
    <incomingServer type="imap">
      <hostname>imap.%EMAILDOMAIN%</hostname>
      <port>993</port>
      <socketType>SSL</socketType>
      <username>%EMAILLOCALPART%</username>
      <authentication>password-cleartext</authentication>
    </incomingServer>
    <outgoingServer type="smtp">
      <hostname>smtp.example.com</hostname>
      <port>587</port>
      <socketType>STARTTLS</socketType>
      <username>%EMAILADDRESS%</username>
    </outgoingServer>
  </emailProvider>
</clientConfig>''';

    test('is read, without a server that does not encrypt', () {
      final found = readAutoconfig(xml, 'me@example.com')!;
      expect(
        found.imap,
        const MailServer('imap.example.com', 993, startsPlain: false),
      );
      expect(found.imapUser, 'me');
      expect(
        found.smtp,
        const MailServer('smtp.example.com', 587, startsPlain: true),
      );
      expect(found.smtpUser, 'me@example.com');
    });

    test('is asked for over an encrypted connection only', () {
      expect(autoconfigAddresses('example.com').map((url) => '$url'), [
        'https://autoconfig.example.com/mail/config-v1.1.xml',
        'https://example.com/.well-known/autoconfig/mail/config-v1.1.xml',
      ]);
    });

    test('that names nothing of use is none', () {
      for (final wrong in [
        '',
        '<html>Not found</html>',
        xml.replaceAll('SSL', 'plain'),
        xml.replaceAll('imap.%EMAILDOMAIN%', 'a b/c'),
        xml.replaceAll('>587<', '>99999<'),
        xml.replaceAll('</outgoingServer>', ''),
      ]) {
        expect(readAutoconfig(wrong, 'me@example.com'), isNull);
      }
    });
  });
}
