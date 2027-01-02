import 'package:fc_client/fc_client.dart' show ApprovalAsk, ApprovalSubject;
import 'package:fc_design/fc_design.dart' show FcIcon;

import '../../words/words.dart';

export 'deed_words.dart';

/// What a tool does, in the terms of people. Several tools do the same, and one
/// tool can do several things.
enum Deed {
  readFile(FcIcon.document, onlyLooks: true),
  writeFile(FcIcon.document, saysAll: true),
  changeFile(FcIcon.edit),
  findFiles(FcIcon.files, onlyLooks: true),
  runCommand(FcIcon.terminal),
  watchCommand(FcIcon.terminal),
  runCode(FcIcon.code),
  searchWeb(FcIcon.web, onlyLooks: true),
  readPage(FcIcon.web, onlyLooks: true),
  useBrowser(FcIcon.web),
  saveSignIns(FcIcon.web, saysAll: true),
  loadSignIns(FcIcon.web, saysAll: true),
  deleteSignIns(FcIcon.web, saysAll: true),
  callService(FcIcon.cloud),
  downloadFile(FcIcon.download, saysAll: true),
  lookAtPicture(FcIcon.image, onlyLooks: true),
  makePicture(FcIcon.image),
  makeVideo(FcIcon.video),
  makeSound(FcIcon.audio),
  changeMemory(FcIcon.memory),
  searchChats(FcIcon.history, onlyLooks: true),
  readSkill(FcIcon.skill, onlyLooks: true),
  changeSkill(FcIcon.skill),
  findSkills(FcIcon.skill, onlyLooks: true),
  installSkill(FcIcon.skill, saysAll: true),
  calculate(FcIcon.table, onlyLooks: true),
  plan(FcIcon.reminders),
  askUser(FcIcon.question, onlyLooks: true),
  getHelp(FcIcon.helper),
  readAgents(FcIcon.agents, onlyLooks: true),
  changeAgents(FcIcon.agents),
  readServices(FcIcon.cloud, onlyLooks: true),
  addService(FcIcon.cloud, saysAll: true),
  removeService(FcIcon.cloud, saysAll: true),
  sendMessage(FcIcon.message, saysAll: true),
  changeMessage(FcIcon.message),
  prepareMessage(FcIcon.message, saysAll: true),
  readMail(FcIcon.mail, onlyLooks: true, saysAll: true),
  sendMail(FcIcon.mail, saysAll: true),
  sortMail(FcIcon.mail),
  callSomebody(FcIcon.talk, saysAll: true),
  readRoutines(FcIcon.routines, onlyLooks: true),
  changeRoutines(FcIcon.routines),
  readCalendar(FcIcon.calendar, onlyLooks: true, saysAll: true),
  changeCalendar(FcIcon.calendar),
  addEvent(FcIcon.calendar, saysAll: true),
  changeEvent(FcIcon.calendar, saysAll: true),
  deleteEvent(FcIcon.calendar, saysAll: true),
  readReminders(FcIcon.reminders, onlyLooks: true, saysAll: true),
  changeReminders(FcIcon.reminders),
  addReminder(FcIcon.reminders, saysAll: true),
  changeReminder(FcIcon.reminders, saysAll: true),
  completeReminder(FcIcon.reminders, saysAll: true),
  deleteReminder(FcIcon.reminders, saysAll: true),
  readContacts(FcIcon.contacts, onlyLooks: true, saysAll: true),
  changeContacts(FcIcon.contacts),
  addContact(FcIcon.contacts, saysAll: true),
  changeContact(FcIcon.contacts, saysAll: true),
  locate(FcIcon.location, onlyLooks: true, saysAll: true),
  readHealth(FcIcon.health, onlyLooks: true, saysAll: true),
  logHealth(FcIcon.health, saysAll: true),
  readActivity(FcIcon.motion, onlyLooks: true, saysAll: true),
  useCamera(FcIcon.camera),
  takePhoto(FcIcon.camera, saysAll: true),
  askForPhoto(FcIcon.camera, saysAll: true),
  scanCode(FcIcon.camera, saysAll: true),
  readPhotos(FcIcon.photos, onlyLooks: true, saysAll: true),
  pickPhotos(FcIcon.photos, saysAll: true),
  readAlarms(FcIcon.alarm, onlyLooks: true, saysAll: true),
  changeAlarms(FcIcon.alarm),
  setAlarm(FcIcon.alarm, saysAll: true),
  startTimer(FcIcon.alarm, saysAll: true),
  cancelAlarm(FcIcon.alarm, saysAll: true),
  readNotifications(FcIcon.notifications, onlyLooks: true, saysAll: true),
  handleNotification(FcIcon.notifications),
  openNotification(FcIcon.notifications, saysAll: true),
  removeNotification(FcIcon.notifications, saysAll: true),
  answerNotification(FcIcon.notifications, saysAll: true),
  readClipboard(FcIcon.clipboard, onlyLooks: true, saysAll: true),
  writeClipboard(FcIcon.clipboard, saysAll: true),
  controlMedia(FcIcon.music),
  speakAloud(FcIcon.audio, saysAll: true),
  getAttention(FcIcon.phone),
  checkPhone(FcIcon.phone, onlyLooks: true),
  showNotice(FcIcon.notifications),
  readApps(FcIcon.apps, onlyLooks: true, saysAll: true),
  openSomething(FcIcon.apps),
  openPage(FcIcon.web, saysAll: true),
  openApp(FcIcon.apps, saysAll: true),
  shareSomething(FcIcon.share, saysAll: true),
  getFiles(FcIcon.attach, saysAll: true),
  readDocument(FcIcon.document, onlyLooks: true, saysAll: true),
  useScreen(FcIcon.screen),
  runShortcut(FcIcon.apps, saysAll: true),
  findTools(FcIcon.tool, onlyLooks: true),
  useDevice(FcIcon.phone),
  buy(FcIcon.payment),
  changeSettings(FcIcon.settings);

  const Deed(this.icon, {this.onlyLooks = false, this.saysAll = false});

  final FcIcon icon;

  /// Nothing is different afterwards.
  final bool onlyLooks;

  /// Its words tell exactly what is done, so that a card with them needs only
  /// the details. The others stand for several things a tool can do.
  final bool saysAll;
}

/// The use of a tool, ready to be put into words.
final class DeedOfTool {
  const DeedOfTool._(this.deed, this.tool, this.target);

  /// [tool] is its name on a machine: this phone, Hermes and OpenClaw have
  /// different ones for the same. [arguments] say what exactly it does.
  ///
  /// [target] is what the machine says it is about, and is preferred to what the
  /// arguments tell.
  factory DeedOfTool(
    String tool,
    Map<String, Object?> arguments, {
    String? target,
  }) {
    // A tool that was found on demand runs inside of another one.
    if (tool == 'tool_call') {
      if (arguments['name'] case final String inner) {
        return DeedOfTool(inner, switch (arguments['arguments']) {
          final Map<String, Object?> inside => inside,
          _ => const {},
        }, target: target);
      }
    }
    final deed = _deedOf(tool, arguments);
    final about = target ?? _targetOf(deed, arguments);
    return DeedOfTool._(deed, tool, about == null ? null : _oneLine(about));
  }

  /// Null for a tool this app does not know.
  final Deed? deed;
  final String tool;

  /// A file, a search, an address, a command. In one line.
  final String? target;

  FcIcon get icon => deed?.icon ?? FcIcon.tool;

  /// "notion_search" of the service "notion" is "Notion: search".
  String readableTool(Words words) {
    final service = RegExp(r'^mcp_{1,2}(.+?)_{1,2}(.+)$').firstMatch(tool);
    if (service != null) {
      return words.appNamed(
        _words(service[1]!),
        _words(service[2]!).toLowerCase(),
      );
    }
    return _words(tool);
  }

  static String _words(String name) {
    final spaced = name
        .replaceAllMapped(
          RegExp('([a-z0-9])([A-Z])'),
          (match) => '${match[1]} ${match[2]!.toLowerCase()}',
        )
        .replaceAll(RegExp(r'[_\-.:/]+'), ' ')
        .trim();
    return spaced.isEmpty
        ? name
        : spaced[0].toUpperCase() + spaced.substring(1);
  }

  static String _oneLine(String text) {
    final line = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    return line.length <= 160 ? line : '${line.substring(0, 159)}…';
  }
}

Deed? _deedOf(String tool, Map<String, Object?> arguments) {
  final action = switch (arguments['action'] ?? arguments['command']) {
    final String action => action,
    _ => '',
  };
  bool isOneOf(Set<String> names) => names.contains(action);
  const reads = {
    'list', 'read', 'get', 'search', 'status', 'calendars', 'events', 'show', //
    'summary', 'view', 'runs',
  };
  final onlyReads = isOneOf(reads);
  return switch (tool) {
    'read_file' || 'read' || 'view' => Deed.readFile,
    'write_file' ||
    'write' ||
    'create_file' ||
    'make_document' => Deed.writeFile,
    'patch' || 'edit' || 'apply_patch' || 'edit_file' => Deed.changeFile,
    'search_files' || 'grep' || 'find' || 'glob' || 'ls' => Deed.findFiles,
    'terminal' || 'exec' || 'bash' || 'shell' => Deed.runCommand,
    'process' ||
    'process_manage' ||
    'read_terminal' ||
    'close_terminal' => Deed.watchCommand,
    'execute_code' || 'code_execution' => Deed.runCode,
    'web_search' => Deed.searchWeb,
    'web_extract' || 'web_fetch' || 'browser_snapshot' => Deed.readPage,
    'browser_sign_ins' => switch (action) {
      'save' => Deed.saveSignIns,
      'load' => Deed.loadSignIns,
      'delete' => Deed.deleteSignIns,
      _ => Deed.useBrowser,
    },
    'http_request' => Deed.callService,
    'web_download' || 'browser_download' => Deed.downloadFile,
    'vision_analyze' ||
    'video_analyze' ||
    'image' ||
    'view_image' => Deed.lookAtPicture,
    'image_generate' => Deed.makePicture,
    'video_generate' => Deed.makeVideo,
    'text_to_speech' || 'tts' || 'music_generate' => Deed.makeSound,
    'memory' || 'memory_write' => Deed.changeMemory,
    'session_search' ||
    'sessions_search' ||
    'sessions_history' ||
    'sessions_list' ||
    'memory_search' ||
    'memory_get' ||
    'transcripts' => Deed.searchChats,
    'skill_view' || 'skills_list' || 'skill_library' => Deed.readSkill,
    'skill_manage' => Deed.changeSkill,
    'skill_hub' => action == 'install' ? Deed.installSkill : Deed.findSkills,
    'calculate' => Deed.calculate,
    'todo_list' || 'todo' || 'update_plan' => Deed.plan,
    'clarify' || 'ask_user' || 'browser_ask_user' => Deed.askUser,
    'delegate_task' ||
    'sessions_spawn' ||
    'sessions_send' ||
    'subagents' ||
    'agents_wait' ||
    'message_agent' => Deed.getHelp,
    'send_message' || 'message' => switch (action) {
      'react' || 'edit' || 'delete' => Deed.changeMessage,
      _ => Deed.sendMessage,
    },
    'email' => switch (action) {
      'send' => Deed.sendMail,
      'mark' || 'move' || 'trash' => Deed.sortMail,
      _ => Deed.readMail,
    },
    'agent_manage' => onlyReads ? Deed.readAgents : Deed.changeAgents,
    'mcp_manage' => switch (action) {
      'add' || 'connect' => Deed.addService,
      'remove' => Deed.removeService,
      _ => Deed.readServices,
    },
    'compose' => action == 'call' ? Deed.callSomebody : Deed.prepareMessage,
    'cronjob_manage' ||
    'cronjob' ||
    'cron' ||
    'automations' => onlyReads ? Deed.readRoutines : Deed.changeRoutines,
    'calendar' => switch (action) {
      _ when onlyReads => Deed.readCalendar,
      'create' || 'add' => Deed.addEvent,
      'update' => Deed.changeEvent,
      'delete' => Deed.deleteEvent,
      _ => Deed.changeCalendar,
    },
    'reminders' => switch (action) {
      _ when onlyReads => Deed.readReminders,
      'create' || 'add' => Deed.addReminder,
      'update' => Deed.changeReminder,
      'complete' => Deed.completeReminder,
      'delete' => Deed.deleteReminder,
      _ => Deed.changeReminders,
    },
    'contacts' => switch (action) {
      _ when onlyReads => Deed.readContacts,
      'create' || 'add' => Deed.addContact,
      'update' => Deed.changeContact,
      _ => Deed.changeContacts,
    },
    'location' || 'mobile_location' => Deed.locate,
    'health' => action == 'log' ? Deed.logHealth : Deed.readHealth,
    'activity' => Deed.readActivity,
    'camera' => switch (action) {
      'photos' => Deed.readPhotos,
      'pick' => Deed.pickPhotos,
      'take' => Deed.askForPhoto,
      'snap' => Deed.takePhoto,
      'scan' => Deed.scanCode,
      _ => Deed.useCamera,
    },
    'alarm' => switch (action) {
      _ when onlyReads => Deed.readAlarms,
      'set' => Deed.setAlarm,
      'timer' => Deed.startTimer,
      'cancel' => Deed.cancelAlarm,
      _ => Deed.changeAlarms,
    },
    'notifications' => switch (action) {
      _ when action.isEmpty || onlyReads => Deed.readNotifications,
      'open' => Deed.openNotification,
      'dismiss' => Deed.removeNotification,
      'reply' => Deed.answerNotification,
      _ => Deed.handleNotification,
    },
    'clipboard' => onlyReads ? Deed.readClipboard : Deed.writeClipboard,
    'media' => action == 'speak' ? Deed.speakAloud : Deed.controlMedia,
    'phone_status' || 'host_status' => Deed.checkPhone,
    'signal' => Deed.getAttention,
    'notify' => switch (action) {
      'list' => Deed.readReminders,
      'cancel' => Deed.deleteReminder,
      _ when arguments['at'] != null || arguments['time'] != null =>
        Deed.addReminder,
      _ => Deed.showNotice,
    },
    'open' => switch (action) {
      'url' => Deed.openPage,
      'app' => Deed.openApp,
      'pages' => Deed.readApps,
      _ => Deed.openSomething,
    },
    'share' => Deed.shareSomething,
    'files_from_user' => Deed.getFiles,
    'pdf' || 'read_document' => Deed.readDocument,
    'screen' when action == 'apps' => Deed.readApps,
    'screen' || 'computer' || 'computer_use' || 'mobile_ui' => Deed.useScreen,
    'run_shortcut' => Deed.runShortcut,
    'tool_search' || 'tool_describe' => Deed.findTools,
    'nodes' || 'device' => Deed.useDevice,
    _ when tool.startsWith('browser') => Deed.useBrowser,
    _ => null,
  };
}

String? _targetOf(Deed? deed, Map<String, Object?> arguments) {
  const names = {
    Deed.runCommand: ['command'],
    Deed.runCode: ['language'],
    Deed.searchWeb: ['query'],
    Deed.searchChats: ['query'],
    Deed.findFiles: ['pattern', 'query', 'path'],
    Deed.calculate: ['path', 'expression'],
    Deed.sendMessage: ['to', 'recipient', 'target', 'channel'],
    Deed.changeMessage: ['to', 'target', 'channel'],
    Deed.readMail: ['text', 'from', 'folder'],
    Deed.sendMail: ['subject'],
    Deed.getHelp: ['goal', 'task', 'message'],
    Deed.changeAgents: ['name', 'agent'],
    Deed.addService: ['name', 'url'],
    Deed.removeService: ['name'],
    Deed.saveSignIns: ['name'],
    Deed.loadSignIns: ['name'],
    Deed.deleteSignIns: ['name'],
    Deed.callService: ['url'],
    Deed.downloadFile: ['url'],
    Deed.readSkill: ['name'],
    Deed.changeSkill: ['name'],
    Deed.findSkills: ['query'],
    Deed.installSkill: ['reference'],
    Deed.readContacts: ['query', 'name'],
    Deed.callSomebody: ['to'],
    Deed.openSomething: ['app', 'url', 'place', 'target'],
    Deed.openPage: ['target', 'url'],
    Deed.openApp: ['target', 'app'],
    Deed.runShortcut: ['name'],
  };
  const usual = ['path', 'url', 'file', 'name', 'title', 'query'];
  for (final name in names[deed] ?? usual) {
    switch (arguments[name]) {
      case final String text when text.trim().isNotEmpty:
        return text;
      case [final String first, ...]:
        return first;
    }
  }
  return null;
}

/// What an agent asks for. Null when neither the tool nor the kind of request is
/// known.
Deed? deedOfAsk(ApprovalAsk ask) =>
    switch (ask.toolName) {
      final tool? => DeedOfTool(tool, {'action': ?ask.toolAction}).deed,
      null => null,
    } ??
    ask.subject.deed;

extension on ApprovalSubject {
  Deed? get deed => switch (this) {
    ApprovalSubject.command => Deed.runCommand,
    ApprovalSubject.message => Deed.sendMessage,
    ApprovalSubject.file => Deed.changeFile,
    ApprovalSubject.webRequest => Deed.callService,
    ApprovalSubject.purchase => Deed.buy,
    ApprovalSubject.phone => Deed.useDevice,
    ApprovalSubject.settings => Deed.changeSettings,
    ApprovalSubject.other => null,
  };
}
