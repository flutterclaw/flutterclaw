import '../net/mail_server.dart';
import 'mail_provider.dart';

MailServer _tls(String host, [int port = 993]) =>
    MailServer(host, port, startsPlain: false);

MailServer _out(String host, [int port = 465]) =>
    MailServer(host, port, startsPlain: port == 587);

/// The service [address] belongs to, or null.
MailProvider? providerOf(String address) {
  final domain = address.substring(address.lastIndexOf('@') + 1).toLowerCase();
  for (final provider in knownProviders) {
    for (final known in provider.domains) {
      final fits = known.endsWith('.*')
          ? domain.startsWith(known.substring(0, known.length - 1)) &&
                domain.split('.').length <= 3
          : domain == known;
      if (fits) return provider;
    }
  }
  return null;
}

/// The service that runs [host]: companies and schools have addresses of their
/// own there.
MailProvider? providerAt(String host) {
  final name = host.toLowerCase();
  if (name.endsWith('.office365.com') || name.endsWith('.outlook.com')) {
    return knownProviders.firstWhere((provider) => provider.id == 'outlook');
  }
  return knownProviders
      .where(
        (provider) =>
            provider.imap?.host == name || provider.smtp?.host == name,
      )
      .firstOrNull;
}

/// Services with their servers, as their own help pages give them.
final List<MailProvider> knownProviders = [
  MailProvider(
    id: 'gmail',
    name: 'Gmail',
    domains: const ['gmail.com', 'googlemail.com'],
    imap: _tls('imap.gmail.com'),
    smtp: _out('smtp.gmail.com'),
    access: MailAccess.appPassword,
    page: 'https://myaccount.google.com/apppasswords',
    keepsSent: true,
  ),
  MailProvider(
    id: 'icloud',
    name: 'iCloud',
    domains: const ['icloud.com', 'me.com', 'mac.com'],
    imap: _tls('imap.mail.me.com'),
    smtp: _out('smtp.mail.me.com', 587),
    access: MailAccess.appPassword,
    page: 'https://account.apple.com/account/manage',
    namesByLocalPart: true,
  ),
  const MailProvider(
    id: 'outlook',
    name: 'Outlook',
    domains: [
      'outlook.*', 'hotmail.*', 'live.*', 'msn.com', 'passport.com', //
      'windowslive.com',
    ],
    access: MailAccess.ownSignIn,
  ),
  MailProvider(
    id: 'yahoo-jp',
    name: 'Yahoo! JAPAN',
    domains: const ['yahoo.co.jp', 'ybb.ne.jp'],
    imap: _tls('imap.mail.yahoo.co.jp'),
    smtp: _out('smtp.mail.yahoo.co.jp'),
    hasToAllow: true,
    page: 'https://mail.yahoo.co.jp',
    namesByLocalPart: true,
  ),
  MailProvider(
    id: 'yahoo',
    name: 'Yahoo',
    domains: const ['yahoo.*', 'ymail.com', 'rocketmail.com', 'myyahoo.com'],
    imap: _tls('imap.mail.yahoo.com'),
    smtp: _out('smtp.mail.yahoo.com'),
    access: MailAccess.appPassword,
    page: 'https://login.yahoo.com/account/security',
  ),
  MailProvider(
    id: 'aol',
    name: 'AOL',
    domains: const ['aol.*', 'aim.com'],
    imap: _tls('imap.aol.com'),
    smtp: _out('smtp.aol.com'),
    access: MailAccess.appPassword,
    page: 'https://login.aol.com/account/security',
  ),
  MailProvider(
    id: 'gmx',
    name: 'GMX',
    domains: const ['gmx.de', 'gmx.net', 'gmx.at', 'gmx.ch', 'gmx.li'],
    imap: _tls('imap.gmx.net'),
    smtp: _out('mail.gmx.net'),
    hasToAllow: true,
    page: 'https://www.gmx.net',
  ),
  MailProvider(
    id: 'gmx-com',
    name: 'GMX',
    domains: const ['gmx.com', 'gmx.us', 'gmx.co.uk', 'gmx.fr', 'gmx.es'],
    imap: _tls('imap.gmx.com'),
    smtp: _out('mail.gmx.com'),
    hasToAllow: true,
    page: 'https://www.gmx.com',
  ),
  MailProvider(
    id: 'webde',
    name: 'WEB.DE',
    domains: const ['web.de', 'email.de'],
    imap: _tls('imap.web.de'),
    smtp: _out('smtp.web.de', 587),
    hasToAllow: true,
    page: 'https://web.de',
  ),
  MailProvider(
    id: 'mailcom',
    name: 'mail.com',
    domains: const ['mail.com', 'email.com', 'usa.com', 'post.com'],
    imap: _tls('imap.mail.com'),
    smtp: _out('smtp.mail.com'),
    hasToAllow: true,
    page: 'https://www.mail.com',
  ),
  MailProvider(
    id: 'fastmail',
    name: 'Fastmail',
    domains: const ['fastmail.com', 'fastmail.fm', 'sent.com'],
    imap: _tls('imap.fastmail.com'),
    smtp: _out('smtp.fastmail.com'),
    access: MailAccess.appPassword,
    page: 'https://app.fastmail.com/settings/security',
  ),
  MailProvider(
    id: 'zoho',
    name: 'Zoho',
    domains: const ['zoho.com', 'zohomail.com'],
    imap: _tls('imap.zoho.com'),
    smtp: _out('smtp.zoho.com'),
    hasToAllow: true,
    page: 'https://mail.zoho.com',
  ),
  MailProvider(
    id: 'zoho-eu',
    name: 'Zoho',
    domains: const ['zoho.eu', 'zohomail.eu'],
    imap: _tls('imap.zoho.eu'),
    smtp: _out('smtp.zoho.eu'),
    hasToAllow: true,
    page: 'https://mail.zoho.eu',
  ),
  MailProvider(
    id: 'zoho-in',
    name: 'Zoho',
    domains: const ['zoho.in', 'zohomail.in'],
    imap: _tls('imap.zoho.in'),
    smtp: _out('smtp.zoho.in'),
    hasToAllow: true,
    page: 'https://mail.zoho.in',
  ),
  MailProvider(
    id: 'yandex',
    name: 'Yandex',
    domains: const [
      'yandex.ru', 'yandex.com', 'ya.ru', 'yandex.by', 'yandex.kz', //
      'yandex.ua', 'narod.ru',
    ],
    imap: _tls('imap.yandex.com'),
    smtp: _out('smtp.yandex.com'),
    access: MailAccess.appPassword,
    hasToAllow: true,
    page: 'https://id.yandex.com/security/app-passwords',
  ),
  MailProvider(
    id: 'mailru',
    name: 'Mail.ru',
    domains: const [
      'mail.ru', 'inbox.ru', 'list.ru', 'bk.ru', 'internet.ru', 'xmail.ru', //
    ],
    imap: _tls('imap.mail.ru'),
    smtp: _out('smtp.mail.ru'),
    access: MailAccess.appPassword,
    page: 'https://account.mail.ru/user/2-step-auth/passwords',
  ),
  MailProvider(
    id: 'rambler',
    name: 'Rambler',
    domains: const ['rambler.ru', 'lenta.ru', 'autorambler.ru', 'myrambler.ru'],
    imap: _tls('imap.rambler.ru'),
    smtp: _out('smtp.rambler.ru'),
    hasToAllow: true,
    page: 'https://mail.rambler.ru',
  ),
  MailProvider(
    id: 'qq',
    name: 'QQ Mail',
    domains: const ['qq.com', 'vip.qq.com', 'foxmail.com'],
    imap: _tls('imap.qq.com'),
    smtp: _out('smtp.qq.com'),
    access: MailAccess.appPassword,
    hasToAllow: true,
    page: 'https://mail.qq.com',
  ),
  for (final domain in const ['163.com', '126.com', 'yeah.net'])
    MailProvider(
      id: domain,
      name: 'NetEase $domain',
      domains: [domain],
      imap: _tls('imap.$domain'),
      smtp: _out('smtp.$domain'),
      access: MailAccess.appPassword,
      hasToAllow: true,
      page: 'https://mail.$domain',
    ),
  MailProvider(
    id: 'sina',
    name: 'Sina',
    domains: const ['sina.com', 'sina.cn'],
    imap: _tls('imap.sina.com'),
    smtp: _out('smtp.sina.com'),
    access: MailAccess.appPassword,
    hasToAllow: true,
    page: 'https://mail.sina.com.cn',
  ),
  MailProvider(
    id: 'aliyun',
    name: 'Aliyun',
    domains: const ['aliyun.com'],
    imap: _tls('imap.aliyun.com'),
    smtp: _out('smtp.aliyun.com'),
  ),
  MailProvider(
    id: 'naver',
    name: 'Naver',
    domains: const ['naver.com'],
    imap: _tls('imap.naver.com'),
    smtp: _out('smtp.naver.com'),
    access: MailAccess.appPassword,
    hasToAllow: true,
    page: 'https://mail.naver.com',
    namesByLocalPart: true,
  ),
  MailProvider(
    id: 'daum',
    name: 'Daum',
    domains: const ['daum.net', 'hanmail.net'],
    imap: _tls('imap.daum.net'),
    smtp: _out('smtp.daum.net'),
    access: MailAccess.appPassword,
    hasToAllow: true,
    page: 'https://mail.daum.net',
  ),
  MailProvider(
    id: 'tonline',
    name: 'Telekom',
    domains: const ['t-online.de', 'magenta.de'],
    imap: _tls('secureimap.t-online.de'),
    smtp: _out('securesmtp.t-online.de'),
    access: MailAccess.appPassword,
    page: 'https://email.t-online.de',
  ),
  MailProvider(
    id: 'freenet',
    name: 'freenet',
    domains: const ['freenet.de'],
    imap: _tls('mx.freenet.de'),
    smtp: _out('mx.freenet.de', 587),
  ),
  MailProvider(
    id: 'posteo',
    name: 'Posteo',
    domains: const ['posteo.*'],
    imap: _tls('posteo.de'),
    smtp: _out('posteo.de'),
  ),
  MailProvider(
    id: 'mailbox',
    name: 'mailbox.org',
    domains: const ['mailbox.org'],
    imap: _tls('imap.mailbox.org'),
    smtp: _out('smtp.mailbox.org'),
  ),
  MailProvider(
    id: 'orange',
    name: 'Orange',
    domains: const ['orange.fr', 'wanadoo.fr'],
    imap: _tls('imap.orange.fr'),
    smtp: _out('smtp.orange.fr'),
  ),
  MailProvider(
    id: 'free',
    name: 'Free',
    domains: const ['free.fr'],
    imap: _tls('imap.free.fr'),
    smtp: _out('smtp.free.fr'),
  ),
  MailProvider(
    id: 'laposte',
    name: 'La Poste',
    domains: const ['laposte.net'],
    imap: _tls('imap.laposte.net'),
    smtp: _out('smtp.laposte.net'),
  ),
  MailProvider(
    id: 'libero',
    name: 'Libero',
    domains: const ['libero.it', 'iol.it', 'inwind.it', 'blu.it'],
    imap: _tls('imapmail.libero.it'),
    smtp: _out('smtp.libero.it'),
  ),
  MailProvider(
    id: 'seznam',
    name: 'Seznam',
    domains: const ['seznam.cz', 'email.cz', 'post.cz'],
    imap: _tls('imap.seznam.cz'),
    smtp: _out('smtp.seznam.cz'),
  ),
  MailProvider(
    id: 'wp',
    name: 'WP',
    domains: const ['wp.pl'],
    imap: _tls('imap.wp.pl'),
    smtp: _out('smtp.wp.pl'),
    hasToAllow: true,
    page: 'https://poczta.wp.pl',
  ),
  MailProvider(
    id: 'o2',
    name: 'o2',
    domains: const ['o2.pl', 'tlen.pl', 'go2.pl'],
    imap: _tls('poczta.o2.pl'),
    smtp: _out('poczta.o2.pl'),
    hasToAllow: true,
    page: 'https://poczta.o2.pl',
  ),
  MailProvider(
    id: 'uol',
    name: 'UOL',
    domains: const ['uol.com.br', 'bol.com.br'],
    imap: _tls('imap.uol.com.br'),
    smtp: _out('smtps.uol.com.br'),
  ),
  MailProvider(
    id: 'comcast',
    name: 'Xfinity',
    domains: const ['comcast.net'],
    imap: _tls('imap.comcast.net'),
    smtp: _out('smtp.comcast.net'),
    hasToAllow: true,
    page: 'https://connect.xfinity.com',
  ),
  const MailProvider(
    id: 'proton',
    name: 'Proton Mail',
    domains: ['proton.me', 'protonmail.com', 'protonmail.ch', 'pm.me'],
    access: MailAccess.none,
  ),
  const MailProvider(
    id: 'tuta',
    name: 'Tuta',
    domains: [
      'tuta.com', 'tutanota.com', 'tutanota.de', 'tuta.io', 'tutamail.com', //
      'keemail.me',
    ],
    access: MailAccess.none,
  ),
];
