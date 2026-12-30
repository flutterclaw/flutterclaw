import 'package:fc_client/fc_client.dart' show ChatRef;
import 'package:flutter/foundation.dart' show immutable, mustCallSuper;

/// A page that opens from a list or from another page: what it shows, without
/// how. `pageOf` builds it.
///
/// [name] and [arguments] are part of links and of what is restored after the
/// system has ended the app. They must keep their meaning between versions.
@immutable
sealed class Spot {
  const Spot();

  /// Null for something this version does not know.
  static Spot? parse(String name, List<String> arguments) =>
      switch ((name, arguments)) {
        ('chat', [final machine, final agent, final chat]) => ChatSpot(
          ChatRef(machineId: machine, agentId: agent, chatId: chat),
        ),
        ('chat-details', [final machine, final agent, final chat]) =>
          ChatDetailsSpot(
            ChatRef(machineId: machine, agentId: agent, chatId: chat),
          ),
        ('archived', []) => const ArchivedChatsSpot(),
        ('inbox', []) => const InboxSpot(),
        ('routine', [final machine, final id]) => RoutineSpot(machine, id),
        ('agent', [final machine, final agent]) => AgentSpot(machine, agent),
        ('personality', [final machine, final agent]) => PersonalitySpot(
          machine,
          agent,
        ),
        ('agent-model', [final machine, final agent]) => AgentModelSpot(
          machine,
          agent,
        ),
        ('skills', [final machine, final agent]) => SkillsSpot(machine, agent),
        ('skill', [final machine, final agent, final skill]) => SkillSpot(
          machine,
          agent,
          skill,
        ),
        ('memory', [final machine, final agent]) => MemorySpot(machine, agent),
        ('files', [final machine, final agent, final path]) => FilesSpot(
          machine,
          agent,
          path,
        ),
        ('file', [final machine, final agent, final path]) => FileSpot(
          machine,
          agent,
          path,
        ),
        ('abilities', [final machine, final agent]) => AbilitiesSpot(
          machine,
          agent,
        ),
        ('asking', [final machine, final agent]) => AskingSpot(machine, agent),
        ('accounts', []) => const AccountsSpot(),
        ('account', [final provider]) => AccountSpot(provider),
        ('machines', []) => const MachinesSpot(),
        ('machine', [final machine]) => MachineSpot(machine),
        ('phone', []) => const ThisPhoneSpot(),
        ('server-test', []) => const ServerTestSpot(),
        ('connections', []) => const ConnectionsSpot(),
        ('connection', [final client]) => ConnectionSpot(client),
        ('helper', [final node]) => HelperSpot(node),
        ('channels', []) => const ChannelsSpot(),
        ('channel', [final channel]) => ChannelSpot(channel),
        ('channel-group', [final channel, final group]) => ChannelGroupSpot(
          channel,
          group,
        ),
        ('services', []) => const ServicesSpot(),
        ('service', [final name]) => ServiceSpot(name),
        ('web-search', []) => const WebSearchSpot(),
        ('email', []) => const EmailSpot(),
        ('email-account', [final id]) => EmailAccountSpot(id),
        ('linux', []) => const LinuxSpot(),
        ('lending', []) => const LendingSpot(),
        ('lending-to', [final machine, final agent]) => LendingToSpot(
          machine,
          agent,
        ),
        ('other-apps', []) => const OtherAppsSpot(),
        ('lending-history', []) => const LendingHistorySpot(),
        ('notifications', []) => const NotificationsSpot(),
        ('voice', []) => const VoiceSpot(),
        ('appearance', []) => const AppearanceSpot(),
        ('privacy', []) => const PrivacySpot(),
        ('storage', []) => const StorageSpot(),
        ('usage', []) => const UsageSpot(),
        ('help', []) => const HelpSpot(),
        ('advanced', []) => const AdvancedSpot(),
        ('log', []) => const LogSpot(),
        ('about', []) => const AboutSpot(),
        _ => null,
      };

  String get name;
  List<String> get arguments => const [];

  @override
  bool operator ==(Object other) =>
      other is Spot &&
      other.name == name &&
      _isSame(other.arguments, arguments);

  static bool _isSame(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(name, Object.hashAll(arguments));

  @override
  String toString() => [name, ...arguments].join(' ');
}

// Chats.

final class ChatSpot extends Spot {
  const ChatSpot(this.chat, {this.isToWrite = false});

  final ChatRef chat;

  /// Whether the user has tapped what looks like a field, and expects the
  /// keyboard. No part of the place: whoever comes back to it reads first.
  final bool isToWrite;

  @override
  String get name => 'chat';

  @override
  List<String> get arguments => [chat.machineId, chat.agentId, chat.chatId];
}

/// About one chat: agent, model, files, how full its memory is.
final class ChatDetailsSpot extends Spot {
  const ChatDetailsSpot(this.chat);

  final ChatRef chat;

  @override
  String get name => 'chat-details';

  @override
  List<String> get arguments => [chat.machineId, chat.agentId, chat.chatId];
}

final class ArchivedChatsSpot extends Spot {
  const ArchivedChatsSpot();

  @override
  String get name => 'archived';
}

/// What waits for the user, and what happened in the meantime.
final class InboxSpot extends Spot {
  const InboxSpot();

  @override
  String get name => 'inbox';
}

// Routines.

final class RoutineSpot extends Spot {
  const RoutineSpot(this.machineId, this.routineId);

  final String machineId;
  final String routineId;

  @override
  String get name => 'routine';

  @override
  List<String> get arguments => [machineId, routineId];
}

// Agents.

/// A page about one agent.
sealed class SpotOfAgent extends Spot {
  const SpotOfAgent(this.machineId, this.agentId);

  final String machineId;
  final String agentId;

  @override
  @mustCallSuper
  List<String> get arguments => [machineId, agentId];
}

final class AgentSpot extends SpotOfAgent {
  const AgentSpot(super.machineId, super.agentId);

  @override
  String get name => 'agent';
}

/// Who the agent is, and what it knows about the user.
final class PersonalitySpot extends SpotOfAgent {
  const PersonalitySpot(super.machineId, super.agentId);

  @override
  String get name => 'personality';
}

final class AgentModelSpot extends SpotOfAgent {
  const AgentModelSpot(super.machineId, super.agentId);

  @override
  String get name => 'agent-model';
}

final class SkillsSpot extends SpotOfAgent {
  const SkillsSpot(super.machineId, super.agentId);

  @override
  String get name => 'skills';
}

final class SkillSpot extends SpotOfAgent {
  const SkillSpot(super.machineId, super.agentId, this.skillId);

  final String skillId;

  @override
  String get name => 'skill';

  @override
  List<String> get arguments => [...super.arguments, skillId];
}

final class MemorySpot extends SpotOfAgent {
  const MemorySpot(super.machineId, super.agentId);

  @override
  String get name => 'memory';
}

/// A folder of an agent. The first one is `.`.
final class FilesSpot extends SpotOfAgent {
  const FilesSpot(super.machineId, super.agentId, [this.path = '.']);

  final String path;

  @override
  String get name => 'files';

  @override
  List<String> get arguments => [...super.arguments, path];
}

final class FileSpot extends SpotOfAgent {
  const FileSpot(super.machineId, super.agentId, this.path);

  final String path;

  @override
  String get name => 'file';

  @override
  List<String> get arguments => [...super.arguments, path];
}

/// What an agent can use: tools, services and abilities of the phone.
final class AbilitiesSpot extends SpotOfAgent {
  const AbilitiesSpot(super.machineId, super.agentId);

  @override
  String get name => 'abilities';
}

/// When an agent asks first, and what it may always do.
final class AskingSpot extends SpotOfAgent {
  const AskingSpot(super.machineId, super.agentId);

  @override
  String get name => 'asking';
}

// Settings.

final class AccountsSpot extends Spot {
  const AccountsSpot();

  @override
  String get name => 'accounts';
}

/// One company whose models the phone uses.
final class AccountSpot extends Spot {
  const AccountSpot(this.providerId);

  final String providerId;

  @override
  String get name => 'account';

  @override
  List<String> get arguments => [providerId];
}

final class MachinesSpot extends Spot {
  const MachinesSpot();

  @override
  String get name => 'machines';
}

final class MachineSpot extends Spot {
  const MachineSpot(this.machineId);

  final String machineId;

  @override
  String get name => 'machine';

  @override
  List<String> get arguments => [machineId];
}

/// This phone as a server, with all that is technical. `Destination.server` leads
/// to it, and so do the settings.
final class ThisPhoneSpot extends Spot {
  const ThisPhoneSpot();

  @override
  String get name => 'phone';
}

/// Looks whether everything works that others need to reach the agents here.
final class ServerTestSpot extends Spot {
  const ServerTestSpot();

  @override
  String get name => 'server-test';
}

/// Who can use the agents of this phone from outside.
final class ConnectionsSpot extends Spot {
  const ConnectionsSpot();

  @override
  String get name => 'connections';
}

/// One app or computer that may connect to this phone.
final class ConnectionSpot extends Spot {
  const ConnectionSpot(this.clientId);

  final String clientId;

  @override
  String get name => 'connection';

  @override
  List<String> get arguments => [clientId];
}

/// One device that lends its abilities to the agents of this phone.
final class HelperSpot extends Spot {
  const HelperSpot(this.nodeId);

  final String nodeId;

  @override
  String get name => 'helper';

  @override
  List<String> get arguments => [nodeId];
}

/// The messengers through which people reach the agents of this phone.
final class ChannelsSpot extends Spot {
  const ChannelsSpot();

  @override
  String get name => 'channels';
}

final class ChannelSpot extends Spot {
  const ChannelSpot(this.channelId);

  final String channelId;

  @override
  String get name => 'channel';

  @override
  List<String> get arguments => [channelId];
}

/// A group in which an agent of this phone answers through a messenger.
final class ChannelGroupSpot extends Spot {
  const ChannelGroupSpot(this.channelId, this.groupId);

  final String channelId;
  final String groupId;

  @override
  String get name => 'channel-group';

  @override
  List<String> get arguments => [channelId, groupId];
}

/// Services on the internet whose tools the agents can use: MCP servers.
final class ServicesSpot extends Spot {
  const ServicesSpot();

  @override
  String get name => 'services';
}

final class ServiceSpot extends Spot {
  const ServiceSpot(this.serviceName);

  final String serviceName;

  @override
  String get name => 'service';

  @override
  List<String> get arguments => [serviceName];
}

/// Who finds things on the web for the agents of this phone.
final class WebSearchSpot extends Spot {
  const WebSearchSpot();

  @override
  String get name => 'web-search';
}

/// The email accounts the agents of this phone may use.
final class EmailSpot extends Spot {
  const EmailSpot();

  @override
  String get name => 'email';
}

final class EmailAccountSpot extends Spot {
  const EmailAccountSpot(this.accountId);

  final String accountId;

  @override
  String get name => 'email-account';

  @override
  List<String> get arguments => [accountId];
}

/// The Linux environment in which agents run commands.
final class LinuxSpot extends Spot {
  const LinuxSpot();

  @override
  String get name => 'linux';
}

/// What agents can use on this phone.
final class LendingSpot extends Spot {
  const LendingSpot();

  @override
  String get name => 'lending';
}

/// Whether agents may use the other apps of this phone.
final class OtherAppsSpot extends Spot {
  const OtherAppsSpot();

  @override
  String get name => 'other-apps';
}

final class LendingToSpot extends SpotOfAgent {
  const LendingToSpot(super.machineId, super.agentId);

  @override
  String get name => 'lending-to';
}

final class LendingHistorySpot extends Spot {
  const LendingHistorySpot();

  @override
  String get name => 'lending-history';
}

final class NotificationsSpot extends Spot {
  const NotificationsSpot();

  @override
  String get name => 'notifications';
}

final class VoiceSpot extends Spot {
  const VoiceSpot();

  @override
  String get name => 'voice';
}

final class AppearanceSpot extends Spot {
  const AppearanceSpot();

  @override
  String get name => 'appearance';
}

final class PrivacySpot extends Spot {
  const PrivacySpot();

  @override
  String get name => 'privacy';
}

final class StorageSpot extends Spot {
  const StorageSpot();

  @override
  String get name => 'storage';
}

final class UsageSpot extends Spot {
  const UsageSpot();

  @override
  String get name => 'usage';
}

final class HelpSpot extends Spot {
  const HelpSpot();

  @override
  String get name => 'help';
}

final class AdvancedSpot extends Spot {
  const AdvancedSpot();

  @override
  String get name => 'advanced';
}

/// What happened inside of the app, for a report.
final class LogSpot extends Spot {
  const LogSpot();

  @override
  String get name => 'log';
}

final class AboutSpot extends Spot {
  const AboutSpot();

  @override
  String get name => 'about';
}
