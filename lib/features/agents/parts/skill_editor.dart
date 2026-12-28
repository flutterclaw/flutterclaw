import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'known_agent.dart';
import 'large_text.dart';
import 'revisions.dart';
import 'save_button.dart';
import 'skill_id.dart';
import 'skill_shelf.dart';

/// Writes a new skill for [agent], or changes [skill], whose file says [text].
Future<void> showSkillEditor(
  BuildContext context,
  KnownAgent agent, {
  Skill? skill,
  String text = '',
}) => showFcSheet<void>(
  context,
  title: skill == null
      ? context.words.agentsSkillNew
      : context.words.agentsSkillEdit(skill.title),
  scrolls: false,
  builder: (_) =>
      _SkillEditor(page: context, agent: agent, skill: skill, text: text),
);

class _SkillEditor extends StatefulWidget {
  const _SkillEditor({
    required this.page,
    required this.agent,
    required this.skill,
    required this.text,
  });

  /// Opens the new skill once the sheet is closed.
  final BuildContext page;
  final KnownAgent agent;
  final Skill? skill;

  /// What the file said when the sheet was opened.
  final String text;

  @override
  State<_SkillEditor> createState() => _SkillEditorState();
}

class _SkillEditorState extends State<_SkillEditor> {
  late final _text = SkillText.parse(widget.text);

  /// What the new text is to replace, so that nothing the agent has written in
  /// the meantime is lost unseen.
  late String _base = widget.text;
  bool _hasAgentChanged = false;
  late final _name = TextEditingController(text: widget.skill?.title);
  late final _description = TextEditingController(
    text: _text.description ?? widget.skill?.description,
  );
  late final _body = TextEditingController(text: _text.body);
  final _nameFocus = FocusNode();
  String? _nameError;

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    _description.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final words = context.words;
    final agent = widget.agent;
    final home = agent.home!;
    final revisions = revisionsOf(context);
    final id = widget.skill?.id ?? skillIdOf(_name.text);
    if (id.isEmpty) {
      return _refuseName(
        _name.text.trim().isEmpty
            ? words.agentsNameMissing
            : words.agentsSkillNameLetters,
      );
    }
    if (widget.skill == null) {
      final others = await home.skills(agent.id);
      if (!mounted) return;
      if (others.any((other) => other.name == id)) {
        return _refuseName(words.agentsSkillNameTaken);
      }
    }
    final text = _text.compose(
      name: id,
      description: _description.text.trim().isEmpty
          ? readableName(id)
          : _description.text,
      body: _body.text,
    );
    try {
      await home.writeSkill(agent.id, id, text, base: _base);
    } on Trouble catch (trouble) {
      if (trouble.kind != TroubleKind.changed) rethrow;
      if (widget.skill == null) {
        if (mounted) _refuseName(words.agentsSkillNameTaken);
        return;
      }
      return _yield(home, id);
    }
    revisions.touch(agent.id);
    if (!mounted) return;
    Navigator.pop(context);
    if (widget.skill == null && widget.page.mounted) {
      widget.page.open(SkillSpot(agent.machineId, agent.id, id));
    }
  }

  /// The agent was faster. Its text is only replaced when the user saves again,
  /// knowing that.
  Future<void> _yield(PhoneAgents home, String id) async {
    String now;
    try {
      now = await home.readSkill(widget.agent.id, id);
    } on Trouble catch (trouble) {
      if (trouble.kind != TroubleKind.notFound) rethrow;
      now = '';
    }
    if (!mounted) return;
    FcHaptics.failed();
    setState(() {
      _base = now;
      _hasAgentChanged = true;
    });
  }

  /// Its field says why and comes into view.
  void _refuseName(String why) {
    _nameFocus.requestFocus();
    setState(() => _nameError = why);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final isNew = widget.skill == null;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        FcSpace.x4,
        FcSpace.x2,
        FcSpace.x4,
        FcSpace.x4 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x4,
        children: [
          if (isNew)
            FcTextField(
              controller: _name,
              focusNode: _nameFocus,
              label: words.agentsName,
              hint: words.agentsSkillNameHint,
              error: _nameError,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              onChanged: (_) {
                if (_nameError != null) setState(() => _nameError = null);
              },
            ),
          FcTextField(
            controller: _description,
            label: words.agentsSkillWhen,
            hint: words.agentsSkillWhenHint,
            lines: 2,
            maxLines: linesFor(context, 4),
            textCapitalization: TextCapitalization.sentences,
          ),
          FcTextField(
            controller: _body,
            label: words.agentsSkillHow,
            hint: words.agentsSkillHowHint,
            lines: 8,
            maxLines: 2000,
            error: _hasAgentChanged
                ? words.agentsSkillChanged(widget.agent.name)
                : null,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
          ),
          ListenableBuilder(
            listenable: _body,
            builder: (context, _) =>
                SaveButton(onSave: _body.text.trim().isEmpty ? null : _save),
          ),
        ],
      ),
    );
  }
}
