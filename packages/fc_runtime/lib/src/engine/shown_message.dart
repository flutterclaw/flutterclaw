import 'package:fc_core/fc_core.dart';

import '../api/model_trouble.dart';
import '../api/session.dart';
import 'texts.dart';

/// [row] as people see it. Why a turn failed is stored for developers and told
/// in the language of today.
MessageRecord shownMessage(MessageRecord row, Phrases say, PhoneTime time) =>
    row.displayKind != DisplayKind.failedTurn
    ? row
    : MessageRecord(
        id: row.id,
        sessionId: row.sessionId,
        role: row.role,
        at: row.at,
        text: row.text,
        displayKind: row.displayKind,
        displayText: storedTrouble(row, say, time: time),
        displayData: row.displayData,
        isActive: row.isActive,
        isCompacted: row.isCompacted,
        finish: row.finish,
        submissionId: row.submissionId,
        externalId: row.externalId,
        turnId: row.turnId,
        usage: row.usage,
      );

/// The same for all of [page].
MessagePage shownPage(MessagePage page, Phrases say, PhoneTime time) =>
    MessagePage(
      messages: [for (final row in page.messages) shownMessage(row, say, time)],
      total: page.total,
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
    );
