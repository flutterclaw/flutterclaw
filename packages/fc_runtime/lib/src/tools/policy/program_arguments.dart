import 'shell_command.dart';

/// The arguments of a program: what it works on, and its flags that have a
/// value.
typedef ProgramArguments = ({
  List<String> operands,
  List<({String flag, String value})> values,
});

/// Tells the value of a flag from what the program works on. [short] has the
/// letters of the flags whose value is the rest of the word or the next one, and
/// [long] the names of those whose value is the next word.
///
/// A flag that is missing in both counts as one without a value, so its value
/// is found among the operands.
ProgramArguments splitArguments(
  List<String> arguments, {
  String short = '',
  Set<String> long = const {},
}) {
  final letters = short.isEmpty ? null : RegExp('[$short]');
  final operands = <String>[];
  final values = <({String flag, String value})>[];
  for (var i = 0; i < arguments.length; i++) {
    final word = arguments[i];
    if (!word.startsWith('-') || word.length == 1) {
      operands.add(word);
      continue;
    }
    if (word.startsWith('--')) {
      final equals = word.indexOf('=');
      if (equals > 0) {
        values.add((
          flag: word.substring(0, equals),
          value: word.substring(equals + 1),
        ));
      } else if (long.contains(word) && i + 1 < arguments.length) {
        values.add((flag: word, value: arguments[++i]));
      }
      continue;
    }
    final at = letters == null ? -1 : word.indexOf(letters, 1);
    if (at < 0) continue;
    if (at < word.length - 1) {
      values.add((flag: '-${word[at]}', value: word.substring(at + 1)));
    } else if (i + 1 < arguments.length) {
      values.add((flag: '-${word[at]}', value: arguments[++i]));
    }
  }
  return (operands: operands, values: values);
}

/// Programs that load what is behind an address.
const Set<String> downloaders = {
  'curl', 'wget', 'http', 'https', 'xh', 'aria2c', //
};

/// [arguments] are those of [program], or more when it is given others.
ProgramArguments argumentsOfDownloader(
  ShellProgram program, [
  List<String>? arguments,
]) => splitArguments(
  arguments ?? program.arguments,
  short: switch (program.name) {
    'curl' => 'ACDEFHKPQTUXYbcdehmortuwxyz',
    'wget' => 'ABDIOPQRTUXaeilotw',
    'aria2c' => 'MOTUadijklmostux',
    _ => '',
  },
  long: {...harmlessValues, ...sentValues},
);

/// Flags of downloaders whose value stays here, or is looked at elsewhere.
const Set<String> harmlessValues = {
  '--accept', '--body-data', '--body-file', '--ca-certificate', '--cacert', //
  '--capath', '--cert', '--cert-type', '--ciphers', '--connect-timeout',
  '--continue-at', '--cookie-jar', '--create-file-mode', '--crlfile',
  '--curves', '--cut-dirs', '--data', '--data-ascii', '--data-binary',
  '--data-raw', '--data-urlencode', '--directory-prefix', '--dns-servers',
  '--domains', '--dump-header', '--engine', '--etag-compare', '--etag-save',
  '--exclude-directories', '--exclude-domains', '--form', '--form-string',
  '--hsts', '--include-directories', '--interface', '--json',
  '--keepalive-time', '--key', '--key-type', '--level', '--limit-rate',
  '--local-port', '--max-filesize', '--max-redirect', '--max-redirs',
  '--max-time', '--method', '--netrc-file', '--noproxy', '--output',
  '--output-dir', '--output-document', '--output-file', '--parallel-max',
  '--pass', '--pinnedpubkey', '--post-data', '--post-file', '--private-key',
  '--proto', '--proto-default', '--proto-redir', '--proxy-cacert',
  '--proxy-cert', '--proxy-key', '--proxy-pass', '--pubkey', '--quota',
  '--range', '--rate', '--read-timeout', '--reject', '--request', '--resolve',
  '--retry', '--retry-delay', '--retry-max-time', '--speed-limit',
  '--speed-time', '--stderr', '--timeout', '--tls-max', '--tls13-ciphers',
  '--trace', '--trace-ascii', '--trace-config', '--tries', '--unix-socket',
  '--upload-file', '--url', '--wait', '--waitretry', '--write-out',
};

/// Those whose value goes to a server, or names one.
const Set<String> sentValues = {
  '--aws-sigv4', '--config', '--connect-to', '--cookie', '--doh-url', //
  '--execute', '--ftp-account', '--haproxy-clientip', '--header',
  '--input-file', '--login-options', '--mail-auth', '--mail-from',
  '--mail-rcpt', '--oauth2-bearer', '--password', '--postquote', '--preproxy',
  '--prequote', '--proxy', '--proxy-header', '--proxy-user', '--proxy1.0',
  '--quote', '--referer', '--request-target', '--sasl-authzid', '--socks4',
  '--socks4a', '--socks5', '--socks5-hostname', '--telnet-option',
  '--tlspassword', '--tlsuser', '--url-query', '--user', '--user-agent',
  '--variable',
};
