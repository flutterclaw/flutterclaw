import 'package:fc_phone/fc_phone.dart' show PhoneAbility;

import '../../words/words.dart';
import 'abilities.dart';
import 'deeds.dart';
import 'toolsets.dart';

/// The part of the phone a tool needs. Null for tools that need no permission of
/// the system, or decide about it at every call.
PhoneAbility? abilityOfTool(String tool) => switch (tool) {
  'calendar' => PhoneAbility.calendar,
  'reminders' => PhoneAbility.reminders,
  'contacts' => PhoneAbility.contacts,
  'location' => PhoneAbility.location,
  'health' => PhoneAbility.health,
  'activity' => PhoneAbility.motion,
  'camera' => PhoneAbility.camera,
  'alarm' => PhoneAbility.alarms,
  'notifications' => PhoneAbility.notifications,
  'run_shortcut' => PhoneAbility.shortcuts,
  'screen' => PhoneAbility.screen,
  _ => null,
};

/// What tools are called where nothing happens yet: in lists of what an agent may
/// do. While one is used, `doing` says it.
extension ToolNames on Words {
  /// "Calendar", "Search the web", or "Notion: search" for the tool of a service.
  /// Also takes the name of a set of tools.
  String nameOfTool(String tool) {
    // For people that part is a page of its own.
    if (tool == 'screen') return toolset(tool);
    if (_isAllAbout(tool) case final part?) return ability(part);
    if (aboutToolset(tool) != null) return toolset(tool);
    // What the runtime calls a permission for one address, whatever opens it.
    if (tool == 'web_address') return toolsetDoReadPages;
    if (tool == 'host_status') return appServer;
    final what = DeedOfTool(tool, const {});
    return switch (what.deed) {
      Deed.readFile => toolsetDoReadFiles,
      Deed.writeFile => toolsetDoWriteFiles,
      Deed.changeFile => toolsetDoChangeFiles,
      Deed.findFiles => toolsetDoFindFiles,
      Deed.runCommand => toolset('terminal'),
      Deed.watchCommand => toolsetDoWatchCommands,
      Deed.runCode => toolsetDoRunCode,
      Deed.searchWeb => toolsetDoSearchWeb,
      Deed.readPage => toolsetDoReadPages,
      Deed.useBrowser => toolset('browser'),
      Deed.callService => routinesMayWeb,
      Deed.downloadFile => toolsetDoDownload,
      Deed.lookAtPicture => toolsetDoLookAtPictures,
      Deed.makePicture => toolsetDoMakePictures,
      Deed.makeVideo => toolsetDoMakeVideos,
      Deed.makeSound => toolsetDoMakeSounds,
      Deed.changeMemory => toolset('memory'),
      Deed.searchChats => toolsetDoSearchChats,
      Deed.readSkill => toolsetDoReadSkills,
      Deed.changeSkill => toolsetDoChangeSkills,
      Deed.findSkills || Deed.installSkill => toolset('skills'),
      Deed.calculate => toolsetDoCalculate,
      Deed.plan => toolset('planning'),
      Deed.askUser => toolsetDoAsk,
      Deed.getHelp => toolsetDoGetHelp,
      Deed.sendMessage || Deed.changeMessage => toolset('messaging'),
      Deed.readMail || Deed.sendMail || Deed.sortMail => toolset('email'),
      Deed.readRoutines || Deed.changeRoutines => toolset('automation'),
      Deed.readAgents || Deed.changeAgents => toolset('agents'),
      Deed.readServices ||
      Deed.addService ||
      Deed.removeService => toolset('services'),
      Deed.getAttention => toolsetDoGetAttention,
      // Those of other apps are a part of the phone, and called so.
      Deed.showNotice => settingsNotifications,
      Deed.shareSomething => toolsetDoShare,
      Deed.getFiles => toolsetDoGetFiles,
      Deed.readDocument => toolset('documents'),
      Deed.useScreen => toolset('screen'),
      Deed.findTools => toolsetDoFindTools,
      Deed.useDevice => toolset('nodes'),
      _ => what.readableTool(this),
    };
  }

  /// The same for a routine, which can take no photo but look at some.
  String nameOfToolInRoutine(String tool) =>
      tool == 'camera' ? ability(PhoneAbility.photos) : nameOfTool(tool);

  /// The part of the phone that is all a tool is about.
  static PhoneAbility? _isAllAbout(String tool) => switch (tool) {
    'clipboard' => PhoneAbility.clipboard,
    'compose' => PhoneAbility.messages,
    'media' => PhoneAbility.media,
    'open' => PhoneAbility.apps,
    'phone_status' => PhoneAbility.status,
    _ => abilityOfTool(tool),
  };
}
