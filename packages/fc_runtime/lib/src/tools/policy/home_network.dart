import '../net/host_kind.dart';
import 'named_hosts.dart';
import 'nested_scripts.dart' show printedText;
import 'program_arguments.dart';
import 'script_code.dart' show scriptRunners;
import 'shell_command.dart';
import 'shell_parser.dart';
import 'shell_text.dart';

/// Where a command goes that no server on the internet is: to [devices] in the
/// home network or a VPN, as the command names them, or to the credentials of a
/// cloud machine.
typedef NearbyHosts = ({Set<String> devices, bool isMetadata});

/// The sandbox has the network of the phone, so its programs reach what the
/// tools for the web refuse. This finds the hosts that [programs] are told to
/// talk to. Text that only looks like one is left alone, such as what `grep`
/// searches for.
///
/// Throws a [ShellSyntaxException] when that is too tangled.
NearbyHosts nearbyHostsIn(List<ShellProgram> programs) {
  final devices = <String>{};
  var isMetadata = false;
  for (final program in programs) {
    for (final (written, place) in _namedBy(program)) {
      for (final (:name, :shown) in hostsIn(written)) {
        switch (kindOfHost(name, place: place)) {
          case HostKind.home:
            devices.add(name == shown ? shownHost(name) : shown);
          case HostKind.metadata:
            isMetadata = true;
          case HostKind.thisPhone || HostKind.public:
        }
      }
    }
  }
  return (devices: devices, isMetadata: isMetadata);
}

Iterable<HostWord> _namedBy(ShellProgram program) sync* {
  final ShellProgram(:name, :call) = program;
  for (final redirect in call.redirects) {
    if (_socket.firstMatch(redirect.target) case final match?) {
      yield (match[1]!, HostPlace.certain);
    }
  }
  if (program.startsAnother || _handleText.contains(name)) return;
  for (final word in call.words) {
    if (_proxySetting.firstMatch(word) case final match?) {
      yield (match[1]!, HostPlace.certain);
    }
  }
  // In front of the program: `API=http://nas/ ./report.sh`.
  for (final word in call.words.takeWhile(_isBeforeProgram)) {
    yield* _inSetting(word);
  }
  final arguments = [
    ...program.arguments,
    if (program.isFedByXargs) ...?_given(call)?.split(RegExp(r'\s+')),
  ];
  yield* switch (name) {
    _ when downloaders.contains(name) => _ofDownloader(program, arguments),
    'ssh' ||
    'autossh' ||
    'mosh' ||
    'ssh-copy-id' ||
    'sftp' => _ofSsh(arguments),
    'scp' => _ofCopier(arguments, 'cDFiJloPSX'),
    'rsync' => _ofCopier(arguments, 'BefMT'),
    'git' => _ofGit(arguments),
    'dig' ||
    'drill' ||
    'host' ||
    'nslookup' ||
    'getent' => _ofLookup(arguments),
    'socat' => _ofSocat(arguments),
    _ when _probes.containsKey(name) => _ofProbe(arguments, _probes[name]!),
    _ when _talkers.containsKey(name) => _ofTalker(
      program,
      arguments,
      _talkers[name]!,
    ),
    _ => _ofAny(program, arguments),
  };
  // A script in the command. One in a file is not looked into.
  if (scriptRunners.hasMatch(name)) {
    for (final text in [
      ...program.arguments.where((word) => word.contains(RegExp(r'[\s(]'))),
      ?_given(call),
    ]) {
      yield* hostsInCode(text);
    }
  }
}

Iterable<HostWord> _ofDownloader(
  ShellProgram program,
  List<String> arguments,
) sync* {
  final (:operands, :values) = argumentsOfDownloader(program, arguments);
  // `http GET example.com name=value`
  final isShort = const {'http', 'https', 'xh'}.contains(program.name);
  final addresses = isShort
      ? operands.skipWhile(RegExp(r'^[A-Z]+$').hasMatch).take(1)
      : operands;
  for (final word in addresses) {
    // `http://{nas,example.com}/` in quotes.
    for (final address in expandBraces(word)) {
      yield (address, HostPlace.certain);
    }
  }
  for (final (:flag, :value) in values) {
    if (flag == '--url' || flag == '-x' || _proxyFlag.hasMatch(flag)) {
      yield (value, HostPlace.certain);
    } else if (const {
      '--resolve',
      '--connect-to',
      '--execute',
      '-e',
    }.contains(flag)) {
      yield* hostsWithin(value);
    } else if (const {'-i', '-K', '--input-file', '--config'}.contains(flag) &&
        value == '-') {
      yield* hostsInCode(_given(program.call) ?? '');
    }
  }
}

/// What follows the host runs there and is reached from there.
Iterable<HostWord> _ofSsh(List<String> arguments) sync* {
  final (:operands, :values) = splitArguments(
    arguments,
    short: 'BbcDEeFIiJLlmOoPpQRSWw',
    long: const {'--ssh'},
  );
  for (final word in operands.take(1)) {
    yield (word, HostPlace.certain);
  }
  for (final (:flag, :value) in values) {
    if (flag == '-J') {
      for (final host in value.split(',')) {
        yield (host, HostPlace.certain);
      }
    } else if (const {'-L', '-R', '-W'}.contains(flag)) {
      // `8080:nas:80`, but not `8080:/run/docker.sock`.
      final isSocket = value.contains('/');
      yield* hostsWithin(
        value,
        isSocket ? HostPlace.likely : HostPlace.certain,
      );
    } else if (flag == '-o') {
      yield* hostsWithin(value);
    }
  }
}

/// `scp notes.txt me@nas:` and `rsync -a . nas::backup`.
Iterable<HostWord> _ofCopier(List<String> arguments, String short) sync* {
  final (:operands, :values) = splitArguments(
    arguments,
    short: short,
    long: const {'--rsh', '--password-file', '--exclude', '--include'},
  );
  for (final word in operands) {
    if (word.contains('://')) {
      yield (word, HostPlace.certain);
    } else if (_remotePath.firstMatch(word)?[1] case final host?) {
      yield (host, HostPlace.certain);
    }
  }
  for (final (flag: _, :value) in values) {
    yield* hostsWithin(value);
  }
}

Iterable<HostWord> _ofGit(List<String> arguments) sync* {
  final (:operands, :values) = splitArguments(arguments, short: 'Cc');
  final verb = operands.firstOrNull;
  if (!_gitTalks.contains(verb)) return;
  for (final word in operands.skip(1)) {
    if (word.contains('://')) {
      yield (word, HostPlace.certain);
    } else if (_remotePath.firstMatch(word) case final match?) {
      // `HEAD:main` is a branch, and `nas:site` is only a machine where nothing
      // else can stand.
      final isMachine =
          word.startsWith(RegExp(r'[^:/]+@')) ||
          const {'clone', 'ls-remote', 'remote'}.contains(verb);
      yield (match[1]!, isMachine ? HostPlace.certain : HostPlace.likely);
    }
  }
  for (final (flag: _, :value) in values) {
    yield* _inSetting(value);
  }
}

/// They ask a name server, which is on the network at home when it is named.
Iterable<HostWord> _ofLookup(List<String> arguments) sync* {
  for (final word in arguments) {
    yield word.startsWith('@')
        ? (word.substring(1), HostPlace.certain)
        : (word, HostPlace.likely);
  }
}

/// `TCP:192.168.1.1:80,crnl`, but not `TCP-LISTEN:80`.
Iterable<HostWord> _ofSocat(List<String> arguments) sync* {
  for (final word in arguments) {
    if (_socatTarget.firstMatch(word)?[1] case final host?) {
      yield (host, HostPlace.certain);
    }
  }
}

/// Each of them can be told to look at many machines at once.
Iterable<HostWord> _ofProbe(List<String> arguments, String short) sync* {
  final (:operands, values: _) = splitArguments(
    arguments,
    short: short,
    long: const {
      '--count', '--exclude', '--interface', '--interval', '--script', //
      '--script-args', '--top-ports',
    },
  );
  for (final word in operands) {
    yield (
      word.replaceAllMapped(_range, (match) => match[1] ?? '1'),
      HostPlace.certain,
    );
  }
}

/// The host comes first, and a port may follow.
Iterable<HostWord> _ofTalker(
  ShellProgram program,
  List<String> arguments,
  String short,
) sync* {
  final (:operands, :values) = splitArguments(
    arguments,
    short: short,
    long: const {'--proxy'},
  );
  for (final (index, word) in operands.indexed) {
    yield (word, index == 0 ? HostPlace.certain : HostPlace.likely);
  }
  for (final (:flag, :value) in values) {
    if (flag == '-x' || flag == '--proxy') yield (value, HostPlace.certain);
  }
  // `open 192.168.1.1` for `ftp`.
  yield* hostsWithin(_given(program.call) ?? '');
}

/// A program that nothing is known about.
Iterable<HostWord> _ofAny(ShellProgram program, List<String> arguments) sync* {
  final isClient = _clients.contains(program.name);
  final installs = _installers.contains(program.name);
  var before = '';
  for (final word in arguments) {
    final isNamed = _hostFlag.hasMatch(before) || (isClient && before == '-h');
    if (isNamed && !word.startsWith('-')) {
      yield (word, HostPlace.certain);
    } else {
      // `left-pad@10.0.0.1` is a version.
      yield* _inSetting(word)
          .where((it) => !installs || it.$2 != HostPlace.unsure);
    }
    before = word;
  }
}

/// `--host=nas`, `API=http://nas/` or only the value.
Iterable<HostWord> _inSetting(String word) sync* {
  final setting = _setting.firstMatch(word);
  final value = setting == null ? word : word.substring(setting.end);
  yield (
    value,
    _hostFlag.hasMatch(setting?[1] ?? '') ? HostPlace.certain : placeOf(value),
  );
}

/// What the program reads, when the command itself says it.
String? _given(ShellCall call) =>
    call.input ??
    switch (call.pipedFrom) {
      final source? => printedText(source),
      null => null,
    };

final RegExp _range = RegExp(r'\*|(\d{1,3})[-,][\d,-]+');
final RegExp _socket = RegExp('^/dev/(?:tcp|udp)/([^/]+)/');
final RegExp _proxySetting = RegExp(
  r'^(?:https?|ftp|all|rsync)_proxy=(.+)$',
  caseSensitive: false,
);
final RegExp _proxyFlag = RegExp(
  r'^--(?:pre)?proxy(?:1\.0)?$|^--socks[45]|^--doh-url$|^--dns-servers$',
);
final RegExp _remotePath = RegExp(r'^(?:[^@/\s]+@)?(\[[^\]]+\]|[^@:/\s\[]+):');
final RegExp _socatTarget = RegExp(
  r'^(?:tcp|udp|sctp|openssl|ssl|proxy|socks)[\w-]*(?<!listen|recv|recvfrom|bind)'
  r':(\[[^\]]+\]|[^:,]+)',
  caseSensitive: false,
);
final RegExp _assignment = RegExp(r'^[A-Za-z_]\w*=');

bool _isBeforeProgram(String word) =>
    word == 'env' || _assignment.hasMatch(word);

final RegExp _setting = RegExp(r'^(-{0,2}[A-Za-z_][\w.-]*)=');
final RegExp _hostFlag = RegExp(r'^--?(?:host|hostname|broker|connect)$');

/// They open no connection, whatever they are told, or start other programs that
/// have entries of their own.
const Set<String> _handleText = {
  '', '[', '[[', 'alias', 'awk', 'base64', 'basename', 'cat', 'cd', 'chmod', //
  'chown', 'cp', 'cut', 'date', 'df', 'diff', 'dirname', 'du', 'echo', 'egrep',
  'eval', 'expr', 'false', 'fd', 'fgrep', 'file', 'find', 'flock', 'gawk',
  'grep', 'gunzip', 'gzip', 'head', 'jq', 'kill', 'less', 'ln', 'ls', 'md5sum',
  'mkdir', 'more', 'mv', 'printf', 'read', 'readlink', 'realpath', 'rg', 'rm',
  'rmdir', 'script', 'sed', 'seq', 'sha256sum', 'sleep', 'sort', 'stat', 'su',
  'tail', 'tar', 'tee', 'test', 'touch', 'tr', 'trap', 'tree', 'true', 'uniq',
  'unzip', 'watch', 'wc', 'which', 'xxd', 'yq', 'zip',
};

/// With the letters of the flags whose value could be taken for a host. Numbers
/// never are.
const Map<String, String> _talkers = {
  'nc': _ofNetcat, 'ncat': _ofNetcat, 'netcat': _ofNetcat, 'telnet': 'elnSX', //
  'ftp': '', 'ncftp': 'up', 'lftp': 'ue', 'tftp': 'cglr', 'rlogin': 'l',
  'rsh': 'l', 'smbclient': 'AcDILmnOpstTUW', 'vncviewer': '',
};
const String _ofNetcat = 'eIosTXx';

const Map<String, String> _probes = {
  'ping': 'IMQ', 'ping6': 'IMQ', 'arping': 'IsS', 'fping': 'fIS', //
  'hping3': 'aI', 'traceroute': 'isPM', 'traceroute6': 'is', 'tracepath': '',
  'mtr': 'aFIo', 'nmap': 'eogDS', 'nping': 'eS', 'masscan': 'eop',
  'arp-scan': 'Io', 'ssh-keyscan': 'fOt',
};

const Set<String> _gitTalks = {
  'archive', 'clone', 'config', 'fetch', 'lfs', 'ls-remote', 'pull', 'push', //
  'remote', 'submodule',
};

/// Clients of servers, whose `-h` is the host and not the help.
const Set<String> _clients = {
  'mysql', 'mysqldump', 'mariadb', 'psql', 'pg_dump', 'redis-cli', //
  'mosquitto_pub', 'mosquitto_sub', 'mongosh', 'ldapsearch',
};

const Set<String> _installers = {
  'apk', 'apt', 'apt-get', 'bun', 'bunx', 'cargo', 'gem', 'go', 'npm', 'npx', //
  'pip', 'pip3', 'pipx', 'pnpm', 'poetry', 'uv', 'uvx', 'yarn',
};
