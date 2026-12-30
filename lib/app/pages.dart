import 'package:flutter/widgets.dart';

import '../features/accounts/account_page.dart';
import '../features/accounts/accounts_page.dart';
import '../features/accounts/add_account.dart';
import '../features/agents/abilities_page.dart';
import '../features/agents/agent_model_page.dart';
import '../features/agents/agent_page.dart';
import '../features/agents/agents_page.dart';
import '../features/agents/asking_page.dart';
import '../features/agents/file_page.dart';
import '../features/agents/files_page.dart';
import '../features/agents/find_skills.dart';
import '../features/agents/memory_page.dart';
import '../features/agents/new_agent.dart';
import '../features/agents/personality_page.dart';
import '../features/agents/skill_page.dart';
import '../features/agents/skills_page.dart';
import '../features/channels/channel_group_page.dart';
import '../features/channels/channel_page.dart';
import '../features/channels/channels_page.dart';
import '../features/chat/chat_details_page.dart';
import '../features/chat/chat_page.dart';
import '../features/chats/archived_chats_page.dart';
import '../features/chats/chats_page.dart';
import '../features/email/account_page.dart';
import '../features/email/email_page.dart';
import '../features/inbox/inbox_page.dart';
import '../features/lending/apps/other_apps_page.dart';
import '../features/lending/lending_history_page.dart';
import '../features/lending/lending_page.dart';
import '../features/lending/lending_to_page.dart';
import '../features/machines/add_machine.dart';
import '../features/machines/machine_page.dart';
import '../features/machines/machines_page.dart';
import '../features/machines/move_machine.dart';
import '../features/machines/sign_in_again.dart';
import '../features/routines/edit_routine.dart';
import '../features/routines/routine_page.dart';
import '../features/routines/routines_page.dart';
import '../features/search/search_page.dart';
import '../features/server/connect_page.dart';
import '../features/server/server_mode_page.dart';
import '../features/server/server_page.dart';
import '../features/server/server_test_page.dart';
import '../features/services/service_page.dart';
import '../features/services/services_page.dart';
import '../features/services/web_search_page.dart';
import '../features/settings/about_page.dart';
import '../features/settings/advanced_page.dart';
import '../features/settings/appearance_page.dart';
import '../features/settings/help_page.dart';
import '../features/settings/log_page.dart';
import '../features/settings/notifications_page.dart';
import '../features/settings/privacy_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/storage_page.dart';
import '../features/settings/usage_page.dart';
import '../features/settings/voice_page.dart';
import '../features/talk/talk_page.dart';
import '../features/this_phone/connection_page.dart';
import '../features/this_phone/connections_page.dart';
import '../features/this_phone/helper_page.dart';
import '../features/this_phone/linux_page.dart';
import '../features/welcome/welcome.dart';
import 'navigation/place.dart';

/// The first page of each destination.
Widget listOf(Destination destination) => switch (destination) {
  Destination.chats => const ChatsPage(),
  Destination.server => const ConnectPage(),
  Destination.routines => const RoutinesPage(),
  Destination.agents => const AgentsPage(),
  Destination.search => const SearchPage(),
};

Widget pageOf(Spot spot) => switch (spot) {
  ChatSpot(:final chat, :final isToWrite) => ChatPage(
    chat: chat,
    isToWrite: isToWrite,
  ),
  ChatDetailsSpot(:final chat) => ChatDetailsPage(chat: chat),
  ArchivedChatsSpot() => const ArchivedChatsPage(),
  InboxSpot() => const InboxPage(),
  RoutineSpot(:final machineId, :final routineId) => RoutinePage(
    machineId: machineId,
    routineId: routineId,
  ),
  AgentSpot(:final machineId, :final agentId) => AgentPage(
    machineId: machineId,
    agentId: agentId,
  ),
  PersonalitySpot(:final machineId, :final agentId) => PersonalityPage(
    machineId: machineId,
    agentId: agentId,
  ),
  AgentModelSpot(:final machineId, :final agentId) => AgentModelPage(
    machineId: machineId,
    agentId: agentId,
  ),
  SkillsSpot(:final machineId, :final agentId) => SkillsPage(
    machineId: machineId,
    agentId: agentId,
  ),
  SkillSpot(:final machineId, :final agentId, :final skillId) => SkillPage(
    machineId: machineId,
    agentId: agentId,
    skillId: skillId,
  ),
  MemorySpot(:final machineId, :final agentId) => MemoryPage(
    machineId: machineId,
    agentId: agentId,
  ),
  FilesSpot(:final machineId, :final agentId, :final path) => FilesPage(
    machineId: machineId,
    agentId: agentId,
    path: path,
  ),
  FileSpot(:final machineId, :final agentId, :final path) => FilePage(
    machineId: machineId,
    agentId: agentId,
    path: path,
  ),
  AbilitiesSpot(:final machineId, :final agentId) => AbilitiesPage(
    machineId: machineId,
    agentId: agentId,
  ),
  AskingSpot(:final machineId, :final agentId) => AskingPage(
    machineId: machineId,
    agentId: agentId,
  ),
  AccountsSpot() => const AccountsPage(),
  AccountSpot(:final providerId) => AccountPage(providerId: providerId),
  MachinesSpot() => const MachinesPage(),
  MachineSpot(:final machineId) => MachinePage(machineId: machineId),
  ThisPhoneSpot() => const ServerPage(),
  ServerTestSpot() => const ServerTestPage(),
  ConnectionsSpot() => const ConnectionsPage(),
  ConnectionSpot(:final clientId) => ConnectionPage(clientId: clientId),
  HelperSpot(:final nodeId) => HelperPage(nodeId: nodeId),
  ChannelsSpot() => const ChannelsPage(),
  ChannelSpot(:final channelId) => ChannelPage(channelId: channelId),
  ChannelGroupSpot(:final channelId, :final groupId) => ChannelGroupPage(
    channelId: channelId,
    groupId: groupId,
  ),
  ServicesSpot() => const ServicesPage(),
  ServiceSpot(:final serviceName) => ServicePage(serviceName: serviceName),
  WebSearchSpot() => const WebSearchPage(),
  EmailSpot() => const EmailPage(),
  EmailAccountSpot(:final accountId) => EmailAccountPage(accountId: accountId),
  LinuxSpot() => const LinuxPage(),
  LendingSpot() => const LendingPage(),
  OtherAppsSpot() => const OtherAppsPage(),
  LendingToSpot(:final machineId, :final agentId) => LendingToPage(
    machineId: machineId,
    agentId: agentId,
  ),
  LendingHistorySpot() => const LendingHistoryPage(),
  NotificationsSpot() => const NotificationsPage(),
  VoiceSpot() => const VoicePage(),
  AppearanceSpot() => const AppearancePage(),
  PrivacySpot() => const PrivacyPage(),
  StorageSpot() => const StoragePage(),
  UsageSpot() => const UsagePage(),
  HelpSpot() => const HelpPage(),
  AdvancedSpot() => const AdvancedPage(),
  LogSpot() => const LogPage(),
  AboutSpot() => const AboutPage(),
};

/// All covers but [SettingsCover], which has pages of its own.
Widget pageOfCover(Cover cover) => switch (cover) {
  SettingsCover() => const SettingsPage(),
  SearchCover() => const SearchPage(),
  WelcomeCover() => const Welcome(),
  ServerModeCover() => const ServerModePage(),
  AddAccountCover(:final providerId) => AddAccount(providerId: providerId),
  AddMachineCover(:final input) => AddMachine(input: input),
  MoveMachineCover(:final machineId, :final input) => MoveMachine(
    machineId: machineId,
    input: input,
  ),
  SignInAgainCover(:final machineId) => SignInAgain(machineId: machineId),
  NewAgentCover() => const NewAgent(),
  FindSkillsCover(:final agentId) => FindSkills(agentId: agentId),
  RoutineCover(:final machineId, :final routineId) => EditRoutine(
    machineId: machineId,
    routineId: routineId,
  ),
  TalkCover(:final chat) => TalkPage(chat: chat),
};
