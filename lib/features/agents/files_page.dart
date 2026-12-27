import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/agent_file.dart';
import 'parts/file_deeds.dart';
import 'parts/known_agent.dart';
import 'parts/revisions.dart';

/// A folder of an agent.
class FilesPage extends StatelessWidget {
  const FilesPage({
    required this.machineId,
    required this.agentId,
    required this.path,
    super.key,
  });

  final String machineId;
  final String agentId;
  final String path;

  @override
  Widget build(BuildContext context) => OfAgent.own(
    machineId: machineId,
    agentId: agentId,
    builder: (context, own) => _FilesView(own, path),
  );
}

class _FilesView extends ConsumerWidget {
  const _FilesView(this.own, this.path);

  final OwnAgent own;
  final String path;

  bool get _isFirst => path == '.' || path.isEmpty;

  Future<List<FileEntry>> _load() async =>
      [...await own.home.files(own.profile.id, path)]..sort(
        (a, b) => a.isDirectory != b.isDirectory
            ? (a.isDirectory ? -1 : 1)
            : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final when = When.of(context);
    final revisions = ref.watch(agentRevisions);
    final deeds = FileDeeds(context, ref, own);
    final name = own.profile.name;
    return FcPage(
      title: _isFirst ? words.agentsFiles : nameOf(path),
      grouped: true,
      onRefresh: () async => revisions.touch(own.profile.id),
      primaryAction: FcBarItem(
        id: 'add',
        label: words.appAdd,
        icon: FcIcon.add,
        menu: [
          FcAction(
            label: words.agentsFilesBring,
            icon: FcIcon.document,
            onSelected: () => deeds.bring(path),
          ),
          FcAction(
            label: words.agentsFolderNew,
            icon: FcIcon.files,
            onSelected: () => deeds.createFolder(path),
          ),
        ],
      ),
      slivers: [
        ListenableBuilder(
          listenable: revisions,
          builder: (context, _) => Loaded<List<FileEntry>>.sliver(
            load: _load,
            about: (path, revisions.of(own.profile.id)),
            waiting: const FcSkeleton.rows(6),
            builder: (context, entries, _) => entries.isEmpty
                ? SliverFillRemaining(
                    hasScrollBody: false,
                    child: FcEmpty(
                      icon: FcIcon.files,
                      title: _isFirst
                          ? words.agentsFilesNone(name)
                          : words.agentsFolderNone,
                      text: _isFirst ? words.agentsFilesNoneMore : null,
                      action: words.agentsFilesBring,
                      onAction: () => deeds.bring(path),
                    ),
                  )
                : FcSliverSection(
                    footer: _isFirst ? words.agentsFilesMore(name) : null,
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return FcSwipe(
                        key: ValueKey(entry.path),
                        trailing: [deeds.delete(entry)],
                        child: FcRow(
                          icon: entry.isDirectory
                              ? FcIcon.files
                              : FileKind.of(entry.name).icon,
                          title: entry.name,
                          subtitle: entry.isDirectory
                              ? null
                              : '${words.bytes(entry.bytes)} · '
                                    '${when.day(entry.modifiedAt)}',
                          menu: deeds.of(entry),
                          onTap: () => context.open(
                            entry.isDirectory
                                ? FilesSpot(
                                    own.agent.machineId,
                                    own.profile.id,
                                    entry.path,
                                  )
                                : FileSpot(
                                    own.agent.machineId,
                                    own.profile.id,
                                    entry.path,
                                  ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}
