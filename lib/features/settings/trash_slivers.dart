import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/named_button.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// What was deleted, what files said before an agent changed them, and the way
/// to get rid of all of it.
List<Widget> trashSlivers(
  BuildContext context,
  List<TrashItem> items, {
  required bool Function(Object key) isBusy,
  required void Function(TrashItem item) onRestore,
  required VoidCallback onEmpty,
}) {
  final words = context.words;
  final versions = [
    for (final item in items)
      if (item.kind == TrashKind.version) item,
  ];
  final deleted = [
    for (final item in items)
      if (item.kind != TrashKind.version) item,
  ];
  Widget section(String header, String footer, List<TrashItem> items) =>
      FcSliverSection(
        header: header,
        footer: footer,
        itemCount: items.length,
        itemBuilder: (context, index) => _TrashRow(
          items[index],
          key: ValueKey(items[index].id),
          isBusy: isBusy(items[index].id),
          onRestore: () => onRestore(items[index]),
        ),
      );
  return [
    if (items.isEmpty)
      SliverToBoxAdapter(
        child: FcSection(
          header: words.settingsStorageTrash,
          footer: words.settingsStorageTrashNote,
          children: [
            FcRow(icon: FcIcon.delete, title: words.settingsStorageTrashEmpty),
          ],
        ),
      ),
    if (deleted.isNotEmpty)
      section(
        words.settingsStorageTrash,
        words.settingsStorageTrashNote,
        deleted,
      ),
    if (versions.isNotEmpty)
      section(
        words.settingsStorageVersions,
        words.settingsStorageVersionsNote,
        versions,
      ),
    if (items.isNotEmpty)
      SliverToBoxAdapter(
        child: FcSection(
          children: [
            FcButtonRow(
              label: words.settingsStorageEmptyTrash,
              icon: FcIcon.delete,
              destructive: true,
              busy: isBusy('empty'),
              onPressed: onEmpty,
            ),
          ],
        ),
      ),
  ];
}

class _TrashRow extends StatelessWidget {
  const _TrashRow(
    this.item, {
    required this.isBusy,
    required this.onRestore,
    super.key,
  });

  final TrashItem item;
  final bool isBusy;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    String deleted(String kind) => words.settingsStorageDeletedOn(
      kind,
      When.of(context).date(item.deletedAt),
      When.of(context).date(item.goneAt),
    );
    final (icon, subtitle) = switch (item.kind) {
      TrashKind.agent => (
        FcIcon.agents,
        deleted(words.settingsStorageKindAgent),
      ),
      TrashKind.skill => (
        FcIcon.skill,
        deleted(words.settingsStorageKindSkill),
      ),
      TrashKind.file => (FcIcon.files, deleted(words.settingsStorageKindFile)),
      TrashKind.version => (
        FcIcon.history,
        words.settingsStorageAsUntil(
          When.of(context).within.full(item.deletedAt),
        ),
      ),
    };
    return FcRow(
      icon: icon,
      title: item.name,
      subtitle: subtitle,
      trailing: NamedButton(
        about: item.name,
        child: FcButton(
          label: words.settingsStorageRestore,
          kind: FcButtonKind.plain,
          size: FcButtonSize.small,
          busy: isBusy,
          onPressed: onRestore,
        ),
      ),
    );
  }
}
