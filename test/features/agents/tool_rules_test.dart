import 'package:fc_phone/fc_phone.dart' show PhoneAbility;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/look/abilities.dart';
import 'package:flutterclaw/app/look/deeds.dart';
import 'package:flutterclaw/app/look/tool_rules.dart';
import 'package:flutterclaw/features/agents/parts/rule_choices.dart';
import 'package:flutterclaw/features/agents/parts/toolsets_of_agent.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/words.dart';

import '../../support/app_harness.dart';

void main() {
  group('rules for what a set can do', () {
    final words = lookupWords(const Locale('en'));
    AgentTools having(Map<String, List<String>> sets) => AgentTools(
      sets: [for (final id in sets.keys) Toolset(id, '')],
      tools: [
        for (final MapEntry(key: set, value: names) in sets.entries)
          for (final name in names)
            ToolView(
              descriptor: ToolDescriptor(
                name: name,
                description: '',
                parameters: const {},
                toolset: set,
                risk: ToolRisk.read,
              ),
              isEnabled: true,
              isAvailable: true,
            ),
      ],
    );
    final tools = having(const {
      'web': ['web_search', 'web_extract', 'http_request', 'web_download'],
      'browser': ['browser_click', 'browser_type'],
      'memory': ['memory', 'session_search'],
    });
    RuleChoice choice(String name) =>
        choicesIn('web', tools, words).singleWhere((it) => it.name == name);

    test('each has a name for people, and what has one name is one thing', () {
      expect(
        [for (final it in choicesIn('web', tools, words)) it.name],
        ['Search the web', 'Read web pages', 'Web requests', 'Download files'],
      );
      expect(choicesIn('browser', tools, words), isEmpty);
      // A rule called "memory" counts for the whole set.
      expect(
        [for (final it in choicesIn('memory', tools, words)) it.name],
        ['Search earlier chats'],
      );
    });

    test('a looser one takes the rule for all apart', () {
      Map<String, String?> changes(
        RuleEffect? effect,
        Map<String, Object?> rules,
      ) => changesFor(
        choice('Search the web'),
        effect,
        set: 'web',
        tools: tools,
        rules: rules,
      );
      expect(changes(RuleEffect.allow, const {'web_extract': 'deny'}), {
        'web_search': 'allow',
      });
      expect(changes(RuleEffect.deny, const {'web': 'ask'}), {
        'web_search': 'deny',
      });
      expect(
        changes(RuleEffect.allow, const {'web': 'ask', 'web_extract': 'deny'}),
        {
          'web': null,
          'web_search': 'allow',
          'http_request': 'ask',
          'web_download': 'ask',
        },
      );
    });

    test('one for all takes the place of the others', () async {
      final settings = TestApp().thisPhone.settings;
      settings['approvals.tools'] = {'web_search': 'deny', 'pdf': 'ask'};
      await settings.changeToolRules(
        changesForAll(
          'web',
          RuleEffect.allow,
          tools: tools,
          rules: settings.toolRules,
        ),
      );
      expect(settings.toolRules, {'pdf': 'ask', 'web': 'allow'});
    });

    test('they can differ', () {
      final rules = ToolRules.parse(const {'web_search': 'allow'});
      final all = [
        for (final it in choicesIn('web', tools, words)) ...it.tools,
      ];
      expect(decidedOn(all, rules).differs, isTrue);
      expect(
        decidedOn(choice('Search the web').tools, rules).effect,
        RuleEffect.allow,
      );
    });
  });

  group('sets of tools', () {
    ToolView tool(String name, String set, {String? lacks, RuleEffect? rule}) =>
        ToolView(
          descriptor: ToolDescriptor(
            name: name,
            description: '',
            parameters: const {},
            toolset: set,
            risk: ToolRisk.read,
          ),
          isEnabled: true,
          isAvailable: lacks == null,
          unavailableReason: lacks,
          rule: rule,
        );
    List<ToolsetView> of(
      List<String> sets,
      List<ToolView> tools, {
      Set<PhoneAbility> denied = const {},
      Set<PhoneAbility> switchedOff = const {},
      bool hasLinux = true,
    }) => toolsetsOf(
      AgentTools(sets: [for (final id in sets) Toolset(id, '')], tools: tools),
      disabled: const {'web'},
      isDenied: denied.contains,
      isSwitchedOff: switchedOff.contains,
      hasLinux: hasLinux,
    );

    test('what is off, and what nobody has to see', () {
      final sets = of(
        ['web', 'files', 'discovery'],
        [tool('a', 'web'), tool('b', 'files')],
      );
      expect(
        [for (final set in sets) (set.id, set.isOn)],
        [('web', false), ('files', true)],
      );
    });

    test('Linux is missing, or cannot be had at all', () {
      final tools = [tool('terminal', 'terminal', lacks: 'No')];
      final set = of(['terminal'], tools).single;
      expect(set.isUsable, isFalse);
      expect(set.lacks.single, isA<LacksLinux>());
      expect(of(['terminal'], tools, hasLinux: false), isEmpty);
    });

    test('a permission is missing for a part of the set', () {
      final set = of(
        ['personal'],
        [
          tool('calendar', 'personal', lacks: 'Not allowed'),
          tool('contacts', 'personal'),
        ],
        denied: {PhoneAbility.calendar},
      ).single;
      expect(set.isUsable, isTrue);
      expect(
        (set.lacks.single as LacksPermission).ability,
        PhoneAbility.calendar,
      );
    });

    test('a switch of the phone is off', () {
      const switchedOff = {PhoneAbility.screen, PhoneAbility.notifications};
      final [screen, phone] = of(
        ['screen', 'phone'],
        [
          tool('screen', 'screen'),
          tool('notifications', 'phone'),
          tool('alarm', 'phone'),
        ],
        switchedOff: switchedOff,
      );
      expect([screen.isUsable, phone.isUsable], [false, true]);
      expect(
        [
          for (final set in [screen, phone])
            (set.lacks.single as LacksSwitch).ability,
        ],
        [PhoneAbility.screen, PhoneAbility.notifications],
      );
    });

    test('a rule forbids a part of the set, or all of it', () {
      const deny = RuleEffect.deny;
      final part = of(
        ['files'],
        [
          tool('read_file', 'files', rule: RuleEffect.ask),
          tool('write_file', 'files', rule: deny),
        ],
      ).single;
      expect(part.isUsable, isTrue);
      expect((part.lacks.single as LacksConsent).isWhole, isFalse);

      // Setting up Linux would not help, so nobody is sent there.
      final [files, linux] = of(
        ['files', 'terminal'],
        [
          tool('read_file', 'files', rule: deny),
          tool('write_file', 'files', rule: deny),
          tool('terminal', 'terminal', lacks: 'No', rule: deny),
        ],
      );
      expect([files.isUsable, linux.isUsable], [false, false]);
      for (final set in [files, linux]) {
        expect((set.lacks.single as LacksConsent).isWhole, isTrue);
      }
    });

    test('a service that does not answer has no tools', () {
      final set = of(['mcp-notion'], const []).single;
      expect(set.group, ToolsetGroup.services);
      expect((set.lacks.single as LacksService).name, 'notion');
    });

    test('the rest has no explanation for people', () {
      final set = of(['media'], [tool('image', 'media', lacks: 'No model')]);
      expect(set.single.lacks.single, isA<LacksOther>());
    });
  });

  group('rules for all agents', () {
    final words = lookupWords(const Locale('en'));
    final spanish = lookupWords(const Locale('es'));

    test('are about something people know', () {
      expect(words.aboutToolRule('web_search'), 'Search the web');
      expect(words.aboutToolRule('calendar'), 'Calendar');
      expect(
        words.aboutToolRule('*notification*'),
        words.ability(PhoneAbility.notifications),
      );
      expect(words.aboutToolRule('mcp-notion'), 'Notion');
      expect(words.aboutToolRule('files'), 'Files');
      expect(words.aboutToolRule('personal'), 'Calendar and personal data');
      expect(words.aboutToolRule('mcp_notion_search'), 'Notion: search');
      expect(
        lookupWords(const Locale('zh')).aboutToolRule('mcp_notion_search'),
        'Notion：search',
      );
      expect(words.aboutToolRule('*'), 'Everything');
      expect(words.aboutToolRule('mcp-*'), 'Connectors');
    });

    test('from version 1 never show the name of a tool', () {
      // What can come out of `successorsOf` in the migration.
      for (final about in const [
        'read_file', 'search_files', 'write_file', 'patch', 'terminal', //
        'process', 'web_search', 'web_extract', '*browser*', 'http_request',
        'image_generate', 'text_to_speech', '*media*', 'pdf', 'memory',
        'session_search', 'send_message', 'delegate_task', 'cronjob_manage',
        '*reminder*', '*alarm*', 'skill_manage', 'skills_list', 'compose',
        'clarify', '*camera*', 'files_from_user', '*location*', '*health*',
        'activity', '*contact*', '*calendar*', '*clipboard*',
        'notify', 'skill_hub', 'web_download', 'mcp_manage', '*share*',
        '*shortcut*', 'phone_status', 'open', '*screen*',
      ]) {
        final said = words.aboutToolRule(about);
        expect(said, isNot(contains(RegExp('[_*]'))), reason: about);
        final tool = DeedOfTool(about.replaceAll('*', ''), const {});
        if (tool.deed == null) continue;
        // In English some are called what is left of the name, as "Calendar".
        expect(
          spanish.aboutToolRule(about),
          isNot(tool.readableTool(spanish)),
          reason: '$about has no words',
        );
        // A rule tells of no time. What happens now has other words.
        for (final words in [words, spanish]) {
          expect(words.aboutToolRule(about), isNot(words.doing(tool)));
        }
      }
    });

    test('for one thing that a tool does, say which', () {
      for (final (about, said) in const [
        ('camera(video=true)', 'Camera, only “video”'),
        ('camera(action=read_code)', 'Camera, only “read code”'),
        ('web_search(kind=images)', 'Search the web, only “images”'),
        ('screen(steps=*"action":"type"*)', 'Use other apps, only “type”'),
        (
          'skill_manage(operations=*"action":"delete"*)',
          'Change skills, only “delete”',
        ),
      ]) {
        expect(words.aboutToolRule(about), said);
      }
    });

    test('a pattern is shown as it is, with nothing hidden in it', () {
      expect(words.aboutToolRule('do_*'), 'do_*');
      expect(
        words.aboutToolRule('send_message(target=telegram:*)'),
        'send_message(target=telegram:*)',
      );
      expect(
        words.aboutToolRule('open(target=\u202Emoc.*)'),
        isNot(contains('\u202E')),
      );
    });

    test('what is not understood forbids', () {
      expect(words.toolRuleEffect('pdf', ' Allow '), 'Allowed without asking');
      expect(words.toolRuleEffect('pdf', 'ask'), 'Asks every time');
      for (final effect in ['deny', 'alow', 3, null]) {
        expect(words.toolRuleEffect('pdf', effect), 'Never allowed');
      }
      // Without an argument to look at, it is no condition.
      expect(words.toolRuleEffect('open(url)', 'allow'), 'Never allowed');
      // The agents cannot tell what it is about, so they may do nothing.
      expect(words.aboutToolRule('read file'), 'Everything');
      expect(
        words.toolRuleEffect('read file', 'allow'),
        'Nobody can tell what “read file” is about, so nothing is allowed.',
      );
    });

    test('are read the way the agents read them', () async {
      final settings = FakeThisPhone().settings;
      expect(settings.toolRules, isEmpty);
      settings['approvals.tools'] = <Object?, Object?>{'pdf': 'deny'};
      expect(settings.toolRules, {'pdf': 'deny'});
      settings['approvals.tools'] = 'pdf: deny';
      expect(settings.toolRules, {'*': 'deny'});
      await settings.removeToolRule('*');
      expect(settings.toolRules, isEmpty);
    });

    test('a removed one does not replace what came in the meantime', () async {
      final settings = FakeThisPhone().settings;
      settings['approvals.tools'] = {'pdf': 'deny', 'memory': 'ask'};
      await settings.removeToolRule('pdf');
      expect(settings.toolRules, {'memory': 'ask'});
      await settings.putBackToolRule('memory', 'allow');
      expect(settings.toolRules, {'memory': 'ask'});
      await settings.putBackToolRule('pdf', 'deny');
      expect(settings.toolRules, {'memory': 'ask', 'pdf': 'deny'});
    });
  });
}
