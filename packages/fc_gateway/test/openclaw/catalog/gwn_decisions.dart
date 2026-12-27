/// What this gateway does with each method of the reference.
enum Decision {
  /// Answered from what the phone really has.
  served,

  /// The answer the reference gives when the feature is off.
  neutral,

  /// Known, not advertised, and refused with the reason.
  refused,

  /// Conversations, approvals, devices and the handshake, decided elsewhere.
  core,

  /// Not there: answered like any unknown method.
  absent,

  /// Asked by every node at its start: told that the method is unknown, which
  /// nodes take quietly.
  unknownToNodes,
}

const String _served = '''
health status system-presence
agents.list agents.create agents.update agents.delete agent.identity.get
agents.files.list agents.files.get agents.files.set
models.list models.authStatus
config.get config.schema config.schema.lookup config.patch config.apply
config.set
cron.list cron.get cron.status cron.runs cron.add cron.update cron.remove
cron.run
tools.catalog tools.effective tools.invoke
skills.status skills.bins commands.list
voicewake.get voicewake.set voicewake.routing.get
channels.status usage.cost
users.prefs.get users.prefs.set
node.list node.describe node.rename node.invoke
node.pair.list node.pair.approve node.pair.reject node.pair.remove
node.invoke.result node.invoke.progress node.event
node.pending.pull node.pending.ack node.pending.drain
''';

/// No heartbeat, no updater, no voice and no quota plans on the phone.
const String _neutral = '''
health.ping last-heartbeat update.status usage.status
tts.status tts.providers talk.config talk.catalog
''';

/// Clients may call these although they are not advertised, and are told why
/// it does not work.
const String _refused = '''
logs.tail update.run doctor.memory.status
tts.enable tts.disable tts.setProvider tts.speak tts.convert
talk.speak talk.mode
channels.start channels.stop channels.logout web.login.start web.login.wait
users.self
''';

const String _unknownToNodes = '''
node.skills.update node.pluginTools.update node.runnerInventory.update
node.pluginSurface.refresh
''';

/// Owned by the part of the gateway that runs conversations.
const Set<String> _coreFamilies = {
  'chat',
  'sessions',
  'approval',
  'exec',
  'device',
  'question',
};

const Set<String> _coreMethods = {
  'connect',
  'agent',
  'agent.wait',
  'send',
  'poll',
  'plugin.approval.list',
  'plugin.approval.get',
  'plugin.approval.request',
  'plugin.approval.resolve',
  'plugin.approval.waitDecision',
  'openclaw.approval.list',
};

final Map<String, Decision> _explicit = {
  for (final (text, decision) in const [
    (_served, Decision.served),
    (_neutral, Decision.neutral),
    (_refused, Decision.refused),
    (_unknownToNodes, Decision.unknownToNodes),
  ])
    for (final name in text.split(RegExp(r'\s+')))
      if (name.isNotEmpty) name: decision,
};

/// Every name the table above mentions.
Iterable<String> get decidedNames => _explicit.keys;

Decision decisionFor(String method) =>
    _explicit[method] ??
    (_coreMethods.contains(method) ||
            _coreFamilies.contains(method.split('.').first)
        ? Decision.core
        : Decision.absent);
