import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/look/deeds.dart';
import 'package:flutterclaw/words/words.dart';

void main() {
  final words = lookupWords(const Locale('en'));

  test('the tools of all machines have the same names', () {
    for (final (tool, arguments, deed)
        in <(String, Map<String, Object?>, Deed)>[
          // This phone, Hermes and OpenClaw run commands.
          ('terminal', {'command': 'ls'}, Deed.runCommand),
          ('exec', {'command': 'ls'}, Deed.runCommand),
          ('read_file', {'path': 'a.md'}, Deed.readFile),
          ('read', {'path': 'a.md'}, Deed.readFile),
          ('make_document', {'path': 'a.docx'}, Deed.writeFile),
          ('web_extract', {'urls': <Object?>[]}, Deed.readPage),
          ('web_fetch', {'url': 'https://example.com'}, Deed.readPage),
          ('cronjob', {'action': 'list'}, Deed.readRoutines),
          ('cronjob', {'action': 'create'}, Deed.changeRoutines),
          ('calendar', {'action': 'events'}, Deed.readCalendar),
          ('calendar', {'action': 'delete'}, Deed.deleteEvent),
          ('calendar', {'action': 'merge'}, Deed.changeCalendar),
          ('open', {'action': 'url'}, Deed.openPage),
          ('open', {'action': 'map'}, Deed.openSomething),
          ('open', {'action': 'intent'}, Deed.openSomething),
          ('open', {'action': 'pages'}, Deed.readApps),
          ('compose', {'action': 'email'}, Deed.prepareMessage),
          ('email', {'action': 'search'}, Deed.readMail),
          ('email', {'action': 'send'}, Deed.sendMail),
          ('email', {'action': 'trash'}, Deed.sortMail),
          ('health', {'action': 'log'}, Deed.logHealth),
          ('health', {'action': 'summary'}, Deed.readHealth),
          ('browser_click', {'ref': 'e3'}, Deed.useBrowser),
          ('browser_script', {'action': 'run'}, Deed.useBrowser),
          ('browser_sign_ins', {'action': 'list'}, Deed.useBrowser),
        ]) {
      expect(
        DeedOfTool(tool, arguments).deed,
        deed,
        reason: '$tool $arguments',
      );
    }
  });

  test('a tool that was found on demand is the one it stands for', () {
    final what = DeedOfTool('tool_call', {
      'name': 'web_search',
      'arguments': {'query': 'ferries to Capri'},
    });
    expect(what.deed, Deed.searchWeb);
    expect(what.target, 'ferries to Capri');
  });

  test('says which sign-ins are used', () {
    for (final action in ['save', 'load', 'delete']) {
      final what = DeedOfTool('browser_sign_ins', {
        'action': action,
        'name': 'work',
      });
      expect(what.target, 'work');
    }
  });

  test('says what it is about in one line', () {
    expect(
      DeedOfTool('terminal', {'command': 'cd site\n  npm test\n'}).target,
      'cd site npm test',
    );
    expect(
      DeedOfTool('read_file', {'path': 'a.md'}, target: 'Notes').target,
      'Notes',
    );
    expect(DeedOfTool('todo_list', const {}).target, isNull);
    final long = DeedOfTool('terminal', {'command': 'x' * 500}).target!;
    expect(long, hasLength(160));
    expect(long, endsWith('…'));
  });

  test('unknown tools are readable', () {
    String said(String tool) => words.doing(DeedOfTool(tool, const {}));
    expect(said('mcp_notion_create_page'), contains('Notion: create page'));
    expect(said('mcp__github__list_issues'), contains('Github: list issues'));
    expect(said('fancyNewTool'), contains('Fancy new tool'));
    expect(said('___'), contains('___'));
  });

  test('every deed has its sentences', () {
    // The three switches are exhaustive; this finds texts that are the same.
    final tools = {
      for (final tool in _oneToolPerDeed.entries)
        tool.key: DeedOfTool(tool.value.$1, tool.value.$2),
    };
    for (final MapEntry(key: deed, value: what) in tools.entries) {
      expect(what.deed, deed);
      expect(words.doing(what), isNot(words.did(what)), reason: '$deed');
      expect(words.wants('Vera', deed), startsWith('Vera '), reason: '$deed');
    }
    // A card tells two things apart by its title.
    final titles = {for (final deed in Deed.values) words.wants('Vera', deed)};
    expect(titles, hasLength(Deed.values.length));
  });

  test('a request is named by its tool before its kind', () {
    const chat = ChatRef(machineId: 'm', agentId: 'a', chatId: 'c');
    Deed? deed(ApprovalSubject subject, {String? tool, String? action}) =>
        deedOfAsk(
          ApprovalAsk(
            id: '1',
            chat: chat,
            action: '',
            subject: subject,
            toolName: tool,
            toolAction: action,
          ),
        );
    expect(deed(ApprovalSubject.phone), Deed.useDevice);
    expect(
      deed(ApprovalSubject.phone, tool: 'calendar', action: 'create'),
      Deed.addEvent,
    );
    expect(
      deed(ApprovalSubject.command, tool: 'something_new'),
      Deed.runCommand,
    );
    expect(deed(ApprovalSubject.other), isNull);
    expect(deed(ApprovalSubject.other, tool: 'something_new'), isNull);
  });
}

const Map<Deed, (String, Map<String, Object?>)> _oneToolPerDeed = {
  Deed.readFile: ('read_file', {}),
  Deed.writeFile: ('write_file', {}),
  Deed.changeFile: ('patch', {}),
  Deed.findFiles: ('search_files', {}),
  Deed.runCommand: ('terminal', {}),
  Deed.watchCommand: ('process', {}),
  Deed.runCode: ('execute_code', {}),
  Deed.searchWeb: ('web_search', {}),
  Deed.readPage: ('web_extract', {}),
  Deed.useBrowser: ('browser_navigate', {}),
  Deed.saveSignIns: ('browser_sign_ins', {'action': 'save'}),
  Deed.loadSignIns: ('browser_sign_ins', {'action': 'load'}),
  Deed.deleteSignIns: ('browser_sign_ins', {'action': 'delete'}),
  Deed.callService: ('http_request', {}),
  Deed.downloadFile: ('web_download', {}),
  Deed.lookAtPicture: ('vision_analyze', {}),
  Deed.makePicture: ('image_generate', {}),
  Deed.makeVideo: ('video_generate', {}),
  Deed.makeSound: ('text_to_speech', {}),
  Deed.changeMemory: ('memory', {}),
  Deed.searchChats: ('session_search', {}),
  Deed.readSkill: ('skill_view', {}),
  Deed.changeSkill: ('skill_manage', {}),
  Deed.findSkills: ('skill_hub', {'action': 'search'}),
  Deed.installSkill: ('skill_hub', {'action': 'install'}),
  Deed.calculate: ('calculate', {}),
  Deed.plan: ('todo_list', {}),
  Deed.askUser: ('clarify', {}),
  Deed.getHelp: ('delegate_task', {}),
  Deed.readAgents: ('agent_manage', {'action': 'list'}),
  Deed.changeAgents: ('agent_manage', {'action': 'create'}),
  Deed.readServices: ('mcp_manage', {'action': 'list'}),
  Deed.addService: ('mcp_manage', {'action': 'add'}),
  Deed.removeService: ('mcp_manage', {'action': 'remove'}),
  Deed.sendMessage: ('send_message', {}),
  Deed.changeMessage: ('send_message', {'action': 'delete'}),
  Deed.prepareMessage: ('compose', {}),
  Deed.readRoutines: ('cronjob', {'action': 'list'}),
  Deed.changeRoutines: ('cronjob', {'action': 'create'}),
  Deed.readCalendar: ('calendar', {'action': 'events'}),
  Deed.changeCalendar: ('calendar', {}),
  Deed.addEvent: ('calendar', {'action': 'create'}),
  Deed.changeEvent: ('calendar', {'action': 'update'}),
  Deed.deleteEvent: ('calendar', {'action': 'delete'}),
  Deed.readReminders: ('reminders', {'action': 'list'}),
  Deed.changeReminders: ('reminders', {}),
  Deed.addReminder: ('reminders', {'action': 'create'}),
  Deed.changeReminder: ('reminders', {'action': 'update'}),
  Deed.completeReminder: ('reminders', {'action': 'complete'}),
  Deed.deleteReminder: ('reminders', {'action': 'delete'}),
  Deed.readContacts: ('contacts', {'action': 'search'}),
  Deed.changeContacts: ('contacts', {}),
  Deed.addContact: ('contacts', {'action': 'create'}),
  Deed.changeContact: ('contacts', {'action': 'update'}),
  Deed.locate: ('location', {}),
  Deed.readHealth: ('health', {}),
  Deed.logHealth: ('health', {'action': 'log'}),
  Deed.readActivity: ('activity', {}),
  Deed.useCamera: ('camera', {}),
  Deed.takePhoto: ('camera', {'action': 'snap'}),
  Deed.askForPhoto: ('camera', {'action': 'take'}),
  Deed.scanCode: ('camera', {'action': 'scan'}),
  Deed.pickPhotos: ('camera', {'action': 'pick'}),
  Deed.readPhotos: ('camera', {'action': 'photos'}),
  Deed.readAlarms: ('alarm', {'action': 'list'}),
  Deed.changeAlarms: ('alarm', {}),
  Deed.setAlarm: ('alarm', {'action': 'set'}),
  Deed.startTimer: ('alarm', {'action': 'timer'}),
  Deed.cancelAlarm: ('alarm', {'action': 'cancel'}),
  Deed.readNotifications: ('notifications', {}),
  Deed.handleNotification: ('notifications', {'action': 'snooze'}),
  Deed.openNotification: ('notifications', {'action': 'open'}),
  Deed.removeNotification: ('notifications', {'action': 'dismiss'}),
  Deed.answerNotification: ('notifications', {'action': 'reply'}),
  Deed.readClipboard: ('clipboard', {'action': 'read'}),
  Deed.writeClipboard: ('clipboard', {'action': 'write'}),
  Deed.controlMedia: ('media', {}),
  Deed.speakAloud: ('media', {'action': 'speak'}),
  Deed.getAttention: ('signal', {}),
  Deed.checkPhone: ('phone_status', {}),
  Deed.openSomething: ('open', {}),
  Deed.openPage: ('open', {'action': 'url'}),
  Deed.openApp: ('open', {'action': 'app'}),
  Deed.callSomebody: ('compose', {'action': 'call'}),
  Deed.readApps: ('screen', {'action': 'apps'}),
  Deed.shareSomething: ('share', {}),
  Deed.getFiles: ('files_from_user', {}),
  Deed.readDocument: ('pdf', {}),
  Deed.useScreen: ('screen', {}),
  Deed.runShortcut: ('run_shortcut', {}),
  Deed.findTools: ('tool_search', {}),
  Deed.useDevice: ('nodes', {}),
};
