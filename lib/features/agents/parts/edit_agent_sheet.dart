import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Consumer;

import '../../../app/agent_look.dart';
import '../../../words/words.dart';
import 'changes.dart';
import 'face.dart';
import 'hues.dart';
import 'known_agent.dart';
import 'large_text.dart';
import 'save_button.dart';

/// Changes name, emoji, color and description of an agent of this phone.
Future<void> showEditAgentSheet(BuildContext context, OwnAgent own) async {
  final profile = own.profile;
  final draft = FaceDraft(
    name: profile.name,
    description: profile.description,
    emoji: profile.emoji,
    hue: AgentHue.values[profile.hue % AgentHue.values.length],
  );
  await showFcSheet<void>(
    context,
    title: context.words.agentsEditTitle,
    scrolls: false,
    builder: (context) => _EditAgent(own: own, draft: draft),
  );
}

class _EditAgent extends StatefulWidget {
  const _EditAgent({required this.own, required this.draft});

  final OwnAgent own;

  /// Belongs to the sheet from here on.
  final FaceDraft draft;

  @override
  State<_EditAgent> createState() => _EditAgentState();
}

class _EditAgentState extends State<_EditAgent> {
  @override
  void dispose() {
    widget.draft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final draft = widget.draft;
    if (!draft.check()) return;
    await widget.own.home.change(
      widget.own.profile.id,
      (agent) => agent.copyWith(
        name: draft.trimmedName,
        description: draft.description.text.trim(),
        emoji: draft.emoji,
        hue: draft.hue.index,
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final draft = widget.draft;
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(
        top: FcSpace.x4,
        bottom: MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FacePreview(draft),
          FcSection(
            children: [
              ListenableBuilder(
                listenable: draft,
                builder: (context, _) => FcFieldRow(
                  label: words.agentsName,
                  controller: draft.name,
                  focusNode: draft.nameFocus,
                  error: draft.lacksName ? words.agentsNameMissing : null,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(FaceDraft.longestName),
                  ],
                ),
              ),
              FcFieldRow(
                label: words.agentsDescription,
                hint: words.agentsDescriptionHint,
                controller: draft.description,
                textCapitalization: TextCapitalization.sentences,
                maxLines: linesFor(context, 3),
              ),
            ],
          ),
          FcSection(header: words.agentsColor, children: [FaceHue(draft)]),
          Padding(
            padding: EdgeInsets.fromLTRB(
              FcWidth.of(context).margin,
              FcSpace.x6,
              FcWidth.of(context).margin,
              FcSpace.x4,
            ),
            child: SaveButton(onSave: _save),
          ),
        ],
      ),
    );
  }
}

/// Gives an agent of another machine a color in this app. Its machine does not
/// hear of it.
Future<void> showHueSheet(BuildContext context, KnownAgent agent) =>
    showFcSheet(
      context,
      title: context.words.agentsColor,
      scrolls: false,
      builder: (context) => Consumer(
        builder: (context, ref, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: FcSpace.x4),
            OrbOf(agent.summary, size: 96),
            const SizedBox(height: FcSpace.x6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
              child: HuePicker(
                value: hueOf(
                  context,
                  ref,
                  machineId: agent.machineId,
                  agentId: agent.id,
                ),
                onChanged: (hue) => chooseHue(ref, agent.summary, hue),
              ),
            ),
            const SafeArea(
              top: false,
              minimum: EdgeInsets.only(bottom: FcSpace.x6),
              child: SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
