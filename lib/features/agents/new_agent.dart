import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/group_heading.dart';
import '../../app/parts/model_sheet.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/archetypes.dart';
import 'parts/face.dart';
import 'parts/hues.dart';
import 'parts/model_names.dart';
import 'parts/trying.dart';

/// A new agent on this phone.
///
/// Two steps, who it is and what it is for. Then it is there, and the user talks
/// to it.
class NewAgent extends ConsumerStatefulWidget {
  const NewAgent({super.key});

  @override
  ConsumerState<NewAgent> createState() => _NewAgentState();
}

class _NewAgentState extends ConsumerState<NewAgent> with Trying {
  late final FaceDraft _face;
  final _soul = TextEditingController();
  Archetype? _type;
  ModelRef? _model;
  bool _isAtSecondStep = false;

  /// The cover is about to close, and a second tap must not make another one.
  bool _isMade = false;

  /// What the last archetype has filled in. The user has not touched a field that
  /// still says this, so another archetype may replace it.
  ({String name, String description, String soul}) _given = (
    name: '',
    description: '',
    soul: '',
  );

  @override
  void initState() {
    super.initState();
    _face = FaceDraft(
      hue: freshHue({
        for (final agent in ref.read(thisPhoneProvider).agents.all.value)
          agent.hue,
      }),
    );
    // Whether there is a choice of models is only known with the menu.
    _phoneIn(ref.read(fleetProvider).machines.value)?.models.refresh().ignore();
  }

  @override
  void dispose() {
    _face.dispose();
    _soul.dispose();
    super.dispose();
  }

  void _choose(Archetype type) {
    final words = context.words;
    FcHaptics.selection();
    final name = words.archetypeName(type);
    final description = words.aboutArchetype(type);
    setState(() => _type = type);
    _face
      ..emoji = type.emoji
      ..hue = type.hue;
    void fill(TextEditingController field, String old, String text) {
      if (field.text.trim().isEmpty || field.text == old) field.text = text;
    }

    fill(_face.name, _given.name, name);
    fill(_face.description, _given.description, description);
    _given = (name: name, description: description, soul: _given.soul);
  }

  void setModel(ModelRef? model) => setState(() => _model = model);

  void _next() {
    if (!_face.check()) return;
    FocusScope.of(context).unfocus();
    if (_type case final type?) {
      // Only now is the name known, which the text mentions.
      if (_soul.text.trim().isEmpty || _soul.text == _given.soul) {
        _soul.text = context.words.personality(type, _face.trimmedName);
      }
      _given = (
        name: _given.name,
        description: _given.description,
        soul: _soul.text,
      );
    }
    setState(() {
      trouble = null;
      _isAtSecondStep = true;
    });
  }

  Future<void> _create() async {
    if (_isMade) return;
    final machine = _phoneIn(ref.read(fleetProvider).machines.value);
    if (machine == null || !_face.check()) return;
    AgentProfile? created;
    await tryTo(() async {
      created = await ref
          .read(thisPhoneProvider)
          .agents
          .create(
            AgentDraft(
              name: _face.trimmedName,
              emoji: _face.emoji,
              hue: _face.hue.index,
              description: _face.description.text.trim(),
              soul: _soul.text.trim().isEmpty ? null : _soul.text.trim(),
              model: _model,
            ),
          );
    });
    if (created case final agent? when mounted) {
      _isMade = true;
      FcHaptics.finished();
      startChat(
        context,
        ref,
        agent: AgentSummary(
          machineId: machine.id,
          id: agent.id,
          name: agent.name,
          emoji: agent.emoji,
          description: agent.description,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return PopScope(
      canPop: !_isAtSecondStep,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _isAtSecondStep = false);
      },
      child: ListenableBuilder(
        listenable: _face,
        builder: (context, steps) => AgentTint(hue: _face.hue, child: steps!),
        child: _isAtSecondStep
            ? FcPage(
                key: const ValueKey(2),
                title: words.agentsNewPurpose(_face.trimmedName),
                grouped: true,
                leading: FcBarItem(
                  id: 'back',
                  label: words.appBack,
                  icon: FcIcon.back,
                  onPressed: () => setState(() => _isAtSecondStep = false),
                ),
                slivers: [_Purpose(this)],
                bottom: _Bottom(
                  label: words.agentsCreate(_face.trimmedName),
                  isTinted: true,
                  busy: isTrying,
                  trouble: trouble,
                  onPressed: _create,
                ),
              )
            : FcPage(
                key: const ValueKey(1),
                title: words.agentsNew,
                grouped: true,
                slivers: [_Who(this)],
                bottom: _Bottom(label: words.agentsNext, onPressed: _next),
              ),
      ),
    );
  }
}

/// The first step: a face, a name, a kind.
class _Who extends StatelessWidget {
  const _Who(this.state);

  final _NewAgentState state;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    final face = state._face;
    return SliverList.list(
      children: [
        const SizedBox(height: FcSpace.x4),
        FacePreview(face, size: 128),
        FcSection(
          children: [
            ListenableBuilder(
              listenable: face,
              builder: (context, _) => FcFieldRow(
                label: words.agentsName,
                hint: words.agentsNameHint,
                controller: face.name,
                focusNode: face.nameFocus,
                error: face.lacksName ? words.agentsNameMissing : null,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(FaceDraft.longestName),
                ],
              ),
            ),
          ],
        ),
        _Heading(words.agentsStartFrom),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: margin),
          child: ArchetypeGrid(chosen: state._type, onChosen: state._choose),
        ),
        // Last, because every type brings its own color.
        FcSection(header: words.agentsColor, children: [FaceHue(face)]),
        const SizedBox(height: FcSpace.x6),
      ],
    );
  }
}

/// The second step: what for, how it should be, and with which model.
class _Purpose extends ConsumerWidget {
  const _Purpose(this.state);

  final _NewAgentState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    final face = state._face;
    final phone = _phoneIn(ref.watch(fleetProvider).machines.watch(context));
    final models = phone?.models.menu.watch(context).options.length ?? 0;
    final model = (state._model ?? usualModel(context, ref))?.toString();
    return SliverList.list(
      children: [
        const SizedBox(height: FcSpace.x4),
        Center(
          child: AgentOrb(
            hue: face.hue,
            emoji: face.emoji.isEmpty ? null : face.emoji,
            size: 72,
          ),
        ),
        FcSection(
          children: [
            FcFieldRow(
              label: words.agentsDescription,
              hint: words.agentsDescriptionHint,
              controller: face.description,
              textCapitalization: TextCapitalization.sentences,
              maxLines: linesFor(context, 3),
            ),
          ],
        ),
        _Heading(words.agentsPersonality),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: margin),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FcSpace.form),
              child: FcTextField(
                controller: state._soul,
                hint: words.agentsSoulHint(face.trimmedName),
                help: words.agentsSoulLater,
                lines: 7,
                maxLines: 2000,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
              ),
            ),
          ),
        ),
        // Last, because few people need it, and only when there is a choice.
        if (phone != null && models > 1)
          FcSection(
            children: [
              FcRow(
                icon: FcIcon.model,
                title: words.agentsModel,
                value: modelName(context, phone, model),
                onTap: () => showModelSheet(
                  context,
                  machine: phone,
                  modelId: model,
                  onModel: (option) =>
                      state.setModel(ModelRef.tryParse(option.id)),
                ),
              ),
            ],
          ),
        const SizedBox(height: FcSpace.x6),
      ],
    );
  }
}

Machine? _phoneIn(List<Machine> machines) =>
    machines.where((machine) => machine.kind == MachineKind.phone).firstOrNull;

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      FcWidth.of(context).margin,
      FcSpace.x8,
      FcWidth.of(context).margin,
      FcSpace.x3,
    ),
    child: Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.form),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: GroupHeading(text),
        ),
      ),
    ),
  );
}

/// The way on, within reach of the thumb.
class _Bottom extends StatelessWidget {
  const _Bottom({
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.trouble,
    this.isTinted = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool busy;
  final Trouble? trouble;

  /// In the color of the agent.
  final bool isTinted;

  @override
  Widget build(BuildContext context) => BottomAction(
    trouble: trouble == null ? null : context.words.trouble(trouble!),
    child: FcButton(
      label: label,
      size: FcButtonSize.large,
      expand: true,
      busy: busy,
      tint: isTinted ? AgentTint.of(context) : null,
      onPressed: onPressed,
    ),
  );
}
