import 'package:fc_design/fc_design.dart' show FcIcon;

import '../../words/words.dart';

/// Before the name of a service on the internet whose tools make up a set.
const String _servicePrefix = 'mcp-';

/// Holds the tools that find other tools. It is no choice of the user and never
/// shown.
const String discoveryToolset = 'discovery';

/// The name of the service behind a set, such as `notion`. Null for the sets of
/// the app itself.
String? serviceOfToolset(String id) =>
    id.startsWith(_servicePrefix) && id.length > _servicePrefix.length
    ? id.substring(_servicePrefix.length)
    : null;

FcIcon iconOfToolset(String id) => switch (id) {
  'files' => FcIcon.files,
  'web' => FcIcon.search,
  'browser' => FcIcon.web,
  'memory' => FcIcon.memory,
  'skills' => FcIcon.skill,
  'planning' => FcIcon.check,
  'terminal' => FcIcon.terminal,
  'automation' => FcIcon.routines,
  'agents' => FcIcon.agents,
  'services' => FcIcon.cloud,
  'messaging' => FcIcon.message,
  'email' => FcIcon.mail,
  'media' => FcIcon.image,
  'documents' => FcIcon.document,
  'personal' => FcIcon.calendar,
  'camera' => FcIcon.camera,
  'phone' => FcIcon.phone,
  'screen' => FcIcon.screen,
  'nodes' => FcIcon.connection,
  _ when serviceOfToolset(id) != null => FcIcon.cloud,
  _ => FcIcon.tool,
};

/// What the sets of tools are called. An agent gets them set by set.
extension ToolsetWords on Words {
  /// "Files", "Web search", or the name of a service. A set this version does not
  /// know is shown by its id.
  String toolset(String id) => switch (id) {
    'files' => toolsetFiles,
    'web' => toolsetWeb,
    'browser' => toolsetBrowser,
    'memory' => toolsetMemory,
    'skills' => toolsetSkills,
    'planning' => toolsetPlanning,
    'terminal' => toolsetTerminal,
    'automation' => toolsetAutomation,
    'agents' => toolsetAgents,
    'services' => toolsetServices,
    'messaging' => toolsetMessaging,
    'email' => toolsetEmail,
    'media' => toolsetMedia,
    'documents' => toolsetDocuments,
    'personal' => toolsetPersonal,
    'camera' => toolsetCamera,
    'phone' => toolsetPhone,
    'screen' => toolsetScreen,
    'nodes' => toolsetNodes,
    _ => _readable(serviceOfToolset(id) ?? id),
  };

  /// What the agent does with it, in one sentence. Null for a set this version
  /// does not know.
  String? aboutToolset(String id) => switch (id) {
    'files' => toolsetFilesMore,
    'web' => toolsetWebMore,
    'browser' => toolsetBrowserMore,
    'memory' => toolsetMemoryMore,
    'skills' => toolsetSkillsMore,
    'planning' => toolsetPlanningMore,
    'terminal' => toolsetTerminalMore,
    'automation' => toolsetAutomationMore,
    'agents' => toolsetAgentsMore,
    'services' => toolsetServicesMore,
    'messaging' => toolsetMessagingMore,
    'email' => toolsetEmailMore,
    'media' => toolsetMediaMore,
    'documents' => toolsetDocumentsMore,
    'personal' => toolsetPersonalMore,
    'camera' => toolsetCameraMore,
    'phone' => toolsetPhoneMore,
    'screen' => toolsetScreenMore,
    'nodes' => toolsetNodesMore,
    _ when serviceOfToolset(id) != null => toolsetServiceMore,
    _ => null,
  };
}

/// "google-drive" is "Google drive".
String _readable(String id) {
  final text = id.replaceAll(RegExp('[-_]+'), ' ').trim();
  return text.isEmpty ? id : text[0].toUpperCase() + text.substring(1);
}
