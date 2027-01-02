import 'package:fc_core/fc_core.dart';

/// What makes a command worth a question.
enum CommandFinding {
  remoteCode('remote-code'),
  hiddenScript('hidden-script'),
  computedScript('computed-script'),
  startupFiles('startup-files'),
  recursiveDelete('recursive-delete'),
  bulkDelete('bulk-delete'),
  deleteOutside('delete-outside'),
  wipe('wipe'),
  rawCopy('raw-copy'),
  sqlDelete('sql-delete'),
  gitReset('git-reset'),
  gitClean('git-clean'),
  gitBranchDelete('git-branch-delete'),
  gitForcePush('git-force-push'),
  uninstall('uninstall'),
  publish('publish'),
  upload('upload', onlyAfterUntrusted: true),
  newAddress('new-address', onlyAfterUntrusted: true),
  credentialUpload('credential-upload'),
  cloudMetadata('cloud-metadata'),
  homeNetwork('home-network'),
  rawSocket('raw-socket'),
  reverseShell('reverse-shell'),
  sudo('sudo'),
  worldWritable('world-writable'),
  chownRoot('chown-root'),
  kill('kill'),
  services('services'),
  remoteChange('remote-change'),
  crontab('crontab'),
  instructions('instructions', onlyAfterUntrusted: true, staysForever: true),
  invisibleText('invisible-text');

  const CommandFinding(
    this.id, {
    this.onlyAfterUntrusted = false,
    this.staysForever = false,
  });

  /// The command is on the card as well, with all of them.
  static const int _maxDevices = 5;

  /// Stable name; part of the scope of an "always" answer.
  final String id;

  /// Ordinary by itself, but a way to send data out as long as text of a
  /// stranger is in what the model sees.
  final bool onlyAfterUntrusted;

  /// Changes what the agent reads and follows in every later chat.
  final bool staysForever;

  /// Why the user is asked about this command. [devices] are those that
  /// [homeNetwork] is about.
  String warning(
    Phrases say, {
    Iterable<String> devices = const [],
  }) => switch (this) {
    remoteCode => say('This command runs a script from the internet.'),
    hiddenScript => say(
      'This command runs a script that is encoded, so nobody can read it first.',
    ),
    computedScript => say(
      'This command runs a script that is only known when it runs.',
    ),
    startupFiles => say(
      'This command changes files that set up the system, or who has access to it.',
    ),
    recursiveDelete => say(
      'This command deletes folders with everything in them.',
    ),
    bulkDelete => say('This command deletes every file that it finds.'),
    deleteOutside => say('This command deletes files outside its folder.'),
    wipe => say('This command wipes the content of files.'),
    rawCopy => say('This command copies raw data over a file.'),
    sqlDelete => say('This command deletes data from a database.'),
    gitReset => say(
      'This command throws away changes that were not committed.',
    ),
    gitClean => say('This command deletes files Git does not know.'),
    gitBranchDelete => say(
      'This command deletes a branch that may not be merged.',
    ),
    gitForcePush => say(
      'This command rewrites the history of a remote repository.',
    ),
    uninstall => say('This command removes installed packages.'),
    publish => say('This command publishes a package.'),
    upload => say('This command sends data to a server.'),
    newAddress => say(
      'This command opens an address that the agent has put together itself.',
    ),
    credentialUpload => say(
      'This command sends a file to a server that usually holds passwords or keys.',
    ),
    cloudMetadata => say(
      'This command asks for the credentials of a cloud machine.',
    ),
    homeNetwork => say(
      'This command reaches devices in your home network or VPN: {devices}.',
      {'devices': say.list(devices.take(_maxDevices).toList())},
    ),
    rawSocket => say('This command opens a raw network connection.'),
    reverseShell => say(
      'This command gives another machine control over the sandbox.',
    ),
    sudo => say('This command asks for administrator rights.'),
    worldWritable => say('This command lets everybody change the files.'),
    chownRoot => say('This command hands files over to the administrator.'),
    kill => say('This command forces programs to stop.'),
    services => say('This command stops system services.'),
    remoteChange => say(
      'This command deletes or changes something on another computer.',
    ),
    crontab => say('This command schedules other commands.'),
    instructions => say(
      'This command can change the instructions the agent always follows.',
    ),
    invisibleText => say(
      'This command contains invisible characters, so it may not be what it looks like.',
    ),
  };

  /// What an "always" covers.
  String kind(Phrases say) => switch (this) {
    remoteCode => say('commands that run a script from the internet'),
    hiddenScript => say('commands that run an encoded script'),
    computedScript => say('commands that run a script nobody can read first'),
    startupFiles => say('commands that change how the system is set up'),
    recursiveDelete => say(
      'commands that delete folders with everything in them',
    ),
    bulkDelete => say('commands that delete every file they find'),
    deleteOutside => say('commands that delete files outside their folder'),
    wipe => say('commands that wipe the content of files'),
    rawCopy => say('commands that copy raw data over a file'),
    sqlDelete => say('commands that delete data from a database'),
    gitReset => say('commands that throw away changes'),
    gitClean => say('commands that delete files Git does not know'),
    gitBranchDelete => say('commands that delete a branch'),
    gitForcePush => say(
      'commands that rewrite the history of a remote repository',
    ),
    uninstall => say('commands that remove installed packages'),
    publish => say('commands that publish a package'),
    upload => say('commands that send data to a server'),
    newAddress => say(
      'commands that open addresses the agent has put together itself',
    ),
    credentialUpload => say('commands that send passwords or keys to a server'),
    cloudMetadata => say(
      'commands that ask for the credentials of a cloud machine',
    ),
    homeNetwork => say(
      'commands that reach devices in your home network or VPN',
    ),
    rawSocket => say('commands that open a raw network connection'),
    reverseShell => say(
      'commands that give another machine control over the sandbox',
    ),
    sudo => say('commands that ask for administrator rights'),
    worldWritable => say('commands that let everybody change files'),
    chownRoot => say('commands that hand files over to the administrator'),
    kill => say('commands that force programs to stop'),
    services => say('commands that stop system services'),
    remoteChange => say(
      'commands that delete or change something on another computer',
    ),
    crontab => say('commands that schedule other commands'),
    instructions => say(
      'commands that can change the instructions the agent always follows',
    ),
    invisibleText => say('commands with invisible characters'),
  };
}
