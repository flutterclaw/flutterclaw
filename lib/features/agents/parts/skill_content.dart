import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart' show Trouble, TroubleKind;
import '../../../words/words.dart';
import 'agent_file.dart';
import 'revealed_code.dart';
import 'skill_shelf.dart';

/// What the agent reads. By strangers perhaps, so nothing in it loads by itself.
///
/// When the check has found something, the user has to decide about it, and sees
/// it as it is written: as Markdown a comment or a strange letter would be out
/// of sight.
class SkillInstructions extends ConsumerWidget {
  const SkillInstructions({
    required this.shelf,
    required this.skill,
    required this.revision,
    super.key,
  });

  final SkillShelf shelf;
  final Skill skill;

  /// Another one when the text may have changed.
  final int revision;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shelf = this.shelf;
    final isDoubtful = shelf is PhoneShelf && skill.warnings.isNotEmpty;
    return Loaded<String?>(
      load: () => isDoubtful ? shelf.readFile(skill.id) : shelf.read(skill.id),
      about: (shelf, skill.id, skill.version, isDoubtful, revision),
      waiting: const FcSkeleton.rows(4, leading: false),
      builder: (context, text, _) => text == null || text.isEmpty
          ? const SizedBox.shrink()
          : FcSection(
              header: context.words.agentsSkillInstructions,
              children: [
                FcRowSurface(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: FcSpace.x2),
                    child: isDoubtful
                        ? NaturalText(
                            context.words.revealed(text),
                            style: context.type.code,
                          )
                        : FcMarkdown(
                            text: text,
                            onLink: (address) => _open(context, ref, address),
                          ),
                  ),
                ),
              ],
            ),
    );
  }

  void _open(BuildContext context, WidgetRef ref, Uri address) {
    if (!address.isScheme('https')) return;
    unawaited(
      attempt(context, () => ref.read(outsideProvider).browse(address)),
    );
  }
}

/// The files a skill brings along, for those who want to know. A sliver that
/// takes no room when there are none.
class SkillFiles extends StatefulWidget {
  const SkillFiles({required this.shelf, required this.skill, super.key});

  final PhoneShelf shelf;
  final Skill skill;

  @override
  State<SkillFiles> createState() => _SkillFilesState();
}

class _SkillFilesState extends State<SkillFiles> {
  static const int _atFirst = 5;

  bool _showsAll = false;

  void _show(String file) => showFcSheet<void>(
    context,
    title: nameOf(file),
    initial: 0.9,
    builder: (_) => Loaded<String?>(
      load: () async {
        try {
          return await widget.shelf.readFile(widget.skill.id, file);
        } on Trouble catch (trouble) {
          // Not text.
          if (trouble.kind == TroubleKind.refusedByMachine) return null;
          rethrow;
        }
      },
      waiting: const FcSkeleton.text(8),
      builder: (context, text, _) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: FcSpace.x4,
          vertical: FcSpace.x2,
        ),
        child: text == null
            ? FcEmpty(
                icon: FcIcon.document,
                title: context.words.agentsSkillFileOther,
              )
            // As high as the text, not as the sheet.
            : Align(
                alignment: AlignmentDirectional.topStart,
                heightFactor: 1,
                child: FcCodeBlock(
                  code: revealedCode(text),
                  language: languageOf(file),
                ),
              ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final files = widget.skill.files;
    if (files.isEmpty) return const SliverToBoxAdapter();
    // A button for a single hidden one would take as much room as the file.
    final isShort = !_showsAll && files.length > _atFirst + 1;
    final count = isShort ? _atFirst : files.length;
    return FcSliverSection(
      header: words.agentsFiles,
      itemCount: count + (isShort ? 1 : 0),
      itemBuilder: (context, index) => index == count
          ? FcButtonRow(
              label: words.agentsMoreChats,
              onPressed: () => setState(() => _showsAll = true),
            )
          : FcRow(
              icon: FileKind.of(nameOf(files[index])).icon,
              title: words.revealed(files[index]),
              onTap: () => _show(files[index]),
            ),
    );
  }
}
