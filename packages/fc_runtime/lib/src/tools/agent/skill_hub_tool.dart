import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../api/skill_fault.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../services/skills/skill_editor.dart';
import '../../services/skills/skill_fit.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';

/// `skill_hub`: skills others have published.
///
/// A skill is text the agent follows, so installing one is trusting its author:
/// the card shows where it comes from and what the check of the app found, and
/// every installation is agreed to.
final class SkillHubTool extends Tool
    implements OwnerOnly, LooksUpCalls, WritesStandingText, NeedsConsent {
  SkillHubTool(this._kernel);

  final Kernel _kernel;

  /// What the cards of calls have shown, by call, so that what is installed is
  /// what the user saw.
  final Map<String, String> _shown = {};
  static const int _remembered = 16;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'skill_hub',
    description:
        'Find skills that others have published, and install one for yourself. '
        'search looks in ClawHub; install takes a reference from there, or a '
        'repository such as github:owner/repo/path. The user is asked before '
        'anything is installed. Many are made for a computer; install says what '
        'one does not find here.',
    parameters: schema(
      {
        'action': oneOf(const ['search', 'install'], 'What to do.'),
        'query': text('search: what the skill should help with.'),
        'reference': text('install: what to install.'),
      },
      required: ['action'],
    ),
    toolset: 'skills',
    risk: ToolRisk.read,
    hasUntrustedOutput: true,
    timeout: const Duration(minutes: 3),
    surfaces: const {Surface.app, Surface.client, Surface.directMessage},
  );

  static bool _isInstall(JsonMap arguments) =>
      arguments.str('action')?.trim() == 'install';

  static String _referenceOf(JsonMap arguments) =>
      arguments.text('reference')?.trim() ?? '';

  @override
  ToolRisk riskOf(JsonMap arguments) =>
      _isInstall(arguments) ? ToolRisk.control : ToolRisk.read;

  @override
  bool needsConsent(JsonMap arguments) => _isInstall(arguments);

  @override
  bool writesStandingText(JsonMap arguments, ToolContext context) =>
      _isInstall(arguments);

  @override
  bool get looksUpScope => false;

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      _isInstall(arguments)
      ? _card(say, [
          say('Install a skill: {name}', {
            'name': oneLine(_referenceOf(arguments), 300),
          }),
        ])
      : ToolActionSummary(
          action: say('Search for skills: {query}', {
            'query': oneLine(arguments.text('query') ?? '', 300),
          }),
          explanation: say('Looks for skills that others have published.'),
        );

  static ToolActionSummary _card(
    Phrases say,
    List<String> lines, {
    String? source,
  }) => ToolActionSummary(
    action: lines.join('\n'),
    explanation: say(
      'Installs instructions of somebody else, which the agent then follows.',
    ),
    facts: ActionFacts(operation: 'install', site: source, canBeUndone: true),
  );

  @override
  Future<ToolActionSummary> lookUp(
    JsonMap arguments,
    ToolContext context,
  ) async {
    final say = context.say;
    if (!_isInstall(arguments)) return describe(arguments, say);
    // Some providers give the calls of every turn the same names.
    _shown.remove(context.callId);
    final SkillPreview preview;
    try {
      preview = await context.cancel.race(
        _kernel.skills.preview(_referenceOf(arguments)),
      );
    } on CancelledException {
      rethrow;
    } on SkillRevoked {
      return _card(say, [
        describe(arguments, say).action,
        say(
          'It comes from a place that is known for harmful skills, so nothing '
          'will be installed.',
        ),
      ]);
    } on Object catch (error) {
      if (error is RuntimeRefusal &&
          SkillFault.of(error)?.fault == SkillFault.harmful) {
        return _card(say, [
          describe(arguments, say).action,
          say('ClawHub finds it harmful, so nothing will be installed.'),
        ]);
      }
      return _card(say, [
        describe(arguments, say).action,
        say(
          'It could not be looked at, so nothing will be installed. Try it '
          'again later.',
        ),
      ]);
    }
    if (context.callId case final call?) {
      _shown[call] = preview.hash;
      if (_shown.length > _remembered) _shown.remove(_shown.keys.first);
    }
    return _card(say, [
      say('Install a skill: {name}', {'name': oneLine(preview.name, 100)}),
      say('From: {address}', {'address': oneLine(preview.sourceUrl, 500)}),
      say('Files: {names}', {'names': '${preview.files}'}),
      if (preview.hasScripts) say('It brings scripts that the agent can run.'),
      if (preview.findings.isEmpty)
        say('The check found nothing. That does not prove it is harmless.')
      else ...[
        say('The check found this, so it will be installed turned off:'),
        for (final finding in preview.findings.take(8))
          oneLine(finding.tell(say), 400),
      ],
      if (preview.description.isNotEmpty)
        say('Its author says: {text}', {
          'text': oneLine(preview.description, 500),
        }),
    ], source: Uri.tryParse(preview.sourceUrl)?.host);
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    try {
      return await switch (arguments.str('action')?.trim()) {
        'search' => _search(arguments, context),
        'install' => _install(arguments, context),
        final action => throw ToolFailure('The action "$action" is not known.'),
      };
    } on RuntimeRefusal catch (refusal) {
      throw ToolFailure(
        refusal.detail ?? 'The hub cannot be asked right now.',
        wasExecuted: true,
      );
    }
  }

  Future<ToolResult> _search(JsonMap arguments, ToolContext context) async {
    final found = await context.cancel.race(
      _kernel.skills.search(arguments.text('query') ?? '', limit: 10),
    );
    return ToolResult(
      text: found.isEmpty
          ? 'No skill was found.'
          : canonicalJson({'skills': found.map(_listing).toList()}),
      summary: context.say('Skills found: {count}', {'count': found.length}),
    );
  }

  static JsonMap _listing(SkillListing listing) => withoutNulls({
    'reference': listing.reference,
    'name': listing.name,
    'description': listing.description,
    'author': listing.author.isEmpty ? null : listing.author,
    'official': listing.isVerified ? true : null,
    'installs': listing.installCount,
  });

  Future<ToolResult> _install(JsonMap arguments, ToolContext context) async {
    final reference = _referenceOf(arguments);
    if (reference.isEmpty) {
      throw const ToolFailure('install needs a reference.');
    }
    final shown = _shown.remove(context.callId);
    if (shown == null) {
      // Whoever serves it could fail once on purpose, and then serve anything.
      await context.cancel.race(_kernel.skills.preview(reference));
      throw const ToolFailure(
        'The skill could not be shown to the user. Try again.',
      );
    }
    final skill = await _kernel.skills.installShown(
      context.agentId,
      reference,
      shown,
    );
    return ToolResult(
      text: [
        skill.isEnabled
            ? 'Installed the skill "${skill.name}". Read it with skill_view '
                  'before you follow it.'
            : 'Installed the skill "${skill.name}", turned off because the '
                  'check found something. The user can read the warnings and '
                  'turn it on in the app.',
        if (skill.need case final need?)
          '${tellNeed(need, const Phrases())} Tell the user so, and offer to '
              'adapt the skill to this phone. If they want that and it is '
              'turned on, read it with skill_view, rewrite its SKILL.md with '
              'skill_manage for the tools you have, with "platforms", '
              '"requires_tools" and "requires_toolsets" in its front matter '
              'corrected, and say what you changed. They can also do it '
              'themselves on the page of the skill in the app, with "Adapt it to '
              'this phone".',
      ].join('\n'),
      summary: context.say('Installed: {name}', {'name': skill.name}),
    );
  }
}
