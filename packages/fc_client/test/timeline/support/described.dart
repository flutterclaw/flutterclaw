import 'package:fc_client/src/timeline/file_types.dart';

import '../../support/api.dart';

/// A file that is only named.
final class NamedFile extends ChatFile {
  NamedFile(this.path, {required String anchor, String? mimeType})
    : super(
        id: '$anchor|$path',
        name: fileNameOf(path),
        mimeType: mimeType ?? mimeTypeOf(path),
      );

  final String path;

  @override
  Stream<List<int>> open() => const Stream.empty();
}

ChatFile namedFile(String path, {required String anchor, String? mimeType}) =>
    NamedFile(path, anchor: anchor, mimeType: mimeType);

/// What is on the screen, as text, without what a server does not store:
///
/// - when something began and how long it took,
/// - what a tool reported in one line, and the words it was labeled with,
/// - what was asked, and the remarks of the machine,
/// - what helpers did besides their result.
String described(List<TimelineItem> items) =>
    [for (final item in items) ?_item(item)].join('\n');

/// Every id on the screen, in order.
List<String> idsOf(List<TimelineItem> items) => [
  for (final item in items) ...[
    item.id,
    if (item is Work) ...[for (final entry in item.entries) entry.id],
  ],
];

String? _item(TimelineItem item) => switch (item) {
  UserMessage() =>
    '${item.id} USER ${item.wasSteering ? '(note) ' : ''}'
        '${item.send.runtimeType} ${item.text}${_files(item.files)}',
  AgentReply() =>
    '${item.id} REPLY ${item.end.name} ${item.live?.text ?? item.text}'
        '${item.isLive ? ' (live)' : ''}${_files(item.files)}'
        '${item.footer == null ? '' : ' (${item.footer})'}',
  Work() =>
    '${item.id} WORK${item.isRunning ? ' running' : ''}\n'
        '${item.entries.map((entry) => '  ${_entry(entry)}').join('\n')}',
  TodoList() =>
    '${item.id} TODO '
        '${item.entries.map((e) => '${e.state.name}:${e.text}').join(', ')}',
  ChatFailure() =>
    '${item.id} FAILURE ${item.kind.name}'
        '${item.canContinue ? ' continue' : ''}${item.canRetry ? ' retry' : ''}',
  AskItem() => null,
  SideItem() => null,
  ChatNotice(kind: NoticeKind.message || NoticeKind.compacted) =>
    '${item.id} NOTICE ${item.kind.name}',
  ChatNotice() => null,
};

String _entry(WorkEntry entry) => switch (entry) {
  ToolStep() =>
    '${entry.id} TOOL ${entry.tool} ${entry.state.name} ${entry.arguments} '
        '${entry.target} ${entry.isParallel} <${entry.output}> '
        '${entry.isOutputCut} ${entry.diff}${_files(entry.files)}',
  Thought() =>
    '${entry.id} THOUGHT ${entry.live?.text ?? entry.text}'
        '${entry.live == null ? '' : ' (live)'}',
  Interim() => '${entry.id} INTERIM ${entry.text}',
  Helper() =>
    '${entry.id} HELPER ${entry.goal} ${entry.state.name} '
        '${entry.summary}',
};

String _files(List<ChatFile> files) => files.isEmpty
    ? ''
    : ' [${files.map((file) => (file as NamedFile).path).join(', ')}]';
