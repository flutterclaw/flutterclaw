import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../ports/memory.dart';
import '../../timeline/key_book.dart';
import '../../timeline/timeline_book.dart';
import '../../timeline/waiting_message.dart';
import 'chat_facts.dart';
import 'transcript.dart';

/// The end of a chat as this phone remembers it, to be on the screen before the
/// machine has answered.
abstract final class ChatPage {
  static const int _rows = 60;

  static RememberedPage of(
    TimelineBook book,
    ChatFacts facts, {
    required bool isAtStart,
  }) {
    final rows = book.lastRows(_rows);
    final firstRow = RowPage(rows).firstRow;
    return RememberedPage(
      rows: [for (final row in rows) row.raw],
      facts: {
        'info': facts.toJson(),
        if (rows.isNotEmpty) 'keys': book.keys.toJson(rows),
        if (isAtStart && firstRow == book.stretches.firstRow) 'is_start': true,
        if (book.waiting.unreadNotes case final notes when notes.isNotEmpty)
          'notes': notes,
      },
    );
  }

  /// Adds a note to [turn], which runs in [chat] while that is not open. Nothing
  /// that a machine stores or tells has it until the agent reads it.
  static void addNote(
    ClientMemory memory,
    ChatRef chat, {
    required String id,
    required String text,
    required DateTime at,
    required String? turn,
  }) {
    final page = memory.page(chat) ?? const RememberedPage(rows: []);
    final note = WaitingMessage(
      id: id,
      text: text,
      at: at,
      rowBefore: switch (page.rows.lastOrNull) {
        final last? => HermesMessage.fromJson(last).rowId,
        null => null,
      },
      turn: turn,
    ).noteToJson();
    memory.savePage(
      chat,
      RememberedPage(
        rows: page.rows,
        facts: {
          ...page.facts,
          'notes': [...page.facts.objects('notes'), note],
        },
      ),
    );
  }

  /// The book that shows [page] has to begin with these.
  static KeyBook keysOf(RememberedPage? page) =>
      KeyBook.fromJson(page?.facts.object('keys'));

  static bool isStart(RememberedPage page) => page.facts.flag('is_start');

  static void show(RememberedPage page, TimelineBook book, ChatFacts facts) {
    facts.remember(page.facts.object('info') ?? const {});
    book.showEnd(
      [for (final row in page.rows) HermesMessage.fromJson(row)],
      isStart: isStart(page),
      asOf: book.mark,
    );
    book.waiting.addNotes(page.facts.objects('notes'));
  }
}
