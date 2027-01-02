import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'admission_store.dart';
import 'asked_run_store.dart';
import 'attachment_store.dart';
import 'chat_reminder_store.dart';
import 'codec.dart';
import 'cron_event_store.dart';
import 'cron_store.dart';
import 'delivery_store.dart';
import 'ledger_store.dart';
import 'message_store.dart';
import 'rule_store.dart';
import 'search_store.dart';
import 'session_store.dart';
import 'state_db.dart';
import 'subagent_store.dart';
import 'transcript_store.dart';
import 'usage_store.dart';

export 'state_db.dart' show StateDbInUse;

final Logger _log = Logger('fc.store');

/// Everything the runtime keeps in `state.db`, one object per concern.
///
/// All calls are synchronous. Group calls that belong together in
/// [transaction]; nothing may be awaited inside.
final class StateStore {
  StateStore._(this._db, StoreCodec codec)
    : sessions = SessionStore(_db, codec),
      messages = MessageStore(_db, codec),
      transcript = TranscriptStore(_db),
      search = SearchStore(_db, codec),
      admissions = AdmissionStore(_db, codec),
      receipts = ReceiptStore(_db),
      subagents = SubagentStore(_db),
      deliveries = DeliveryStore(_db, codec),
      cron = CronStore(_db),
      chatReminders = ChatReminderStore(_db),
      askedRuns = AskedRunStore(_db),
      cronEvents = CronEventStore(_db),
      rules = RuleStore(_db),
      usage = UsageStore(_db),
      attachments = AttachmentStore(_db, codec),
      meta = MetaStore(_db);

  /// Opens `state.db` in the data directory [home].
  factory StateStore.open(String home) =>
      StateStore._(StateDb.open('$home/state.db'), StoreCodec(home));

  /// A database that is gone when it is closed, for tests.
  factory StateStore.memory({String home = '/data'}) =>
      StateStore._(StateDb.memory(), StoreCodec(home));

  /// Whether [error] means that `state.db` is damaged, so that the same would
  /// happen every time.
  static bool isDamage(Object error) => StateDb.isDamage(error);

  /// Whether [error] will pass, such as that of a full phone.
  static bool isTemporary(Object error) => StateDb.isTemporary(error);

  /// Whether [error] means that the phone has no space left.
  static bool isFullError(Object error) => StateDb.isFullError(error);

  /// Moves the damaged `state.db` in [home] out of the way of a new one. Returns
  /// where it is.
  static String setAside(String home) => StateDb.setAside('$home/state.db');

  final StateDb _db;

  final SessionStore sessions;
  final MessageStore messages;
  final TranscriptStore transcript;
  final SearchStore search;
  final AdmissionStore admissions;
  final ReceiptStore receipts;
  final SubagentStore subagents;
  final DeliveryStore deliveries;
  final CronStore cron;
  final ChatReminderStore chatReminders;
  final AskedRunStore askedRuns;
  final CronEventStore cronEvents;
  final RuleStore rules;
  final UsageStore usage;
  final AttachmentStore attachments;
  final MetaStore meta;

  /// Runs [body] atomically: all of its writes are kept, or none.
  T transaction<T>(T Function() body) => _db.transaction(body);

  /// Like [transaction], and safe even if the phone loses its power right after.
  /// Costs a write to the flash memory.
  T durable<T>(T Function() body) => _db.durable(body);

  /// Like [transaction], and nothing that is deleted or replaced stays in the
  /// file.
  T erasing<T>(T Function() body) => _db.erasing(body);

  void checkpoint() => _db.checkpoint();

  /// Whether the last write failed because the phone has no space left.
  bool get isFull => _db.isFull;

  /// Called after [isFull] changed.
  set onSpace(void Function() listener) => _db.onSpace = listener;

  /// Copies the database to the new file [path], step by step, with everything
  /// that is written meanwhile. The file is worthless if the stream is cancelled.
  Stream<double> copyTo(String path) => _db.copyTo(path);

  /// Whether this was a copy when it was opened, such as a backup that was
  /// brought back. What was under way in it has gone on where it was made.
  late final bool isCopy = meta.read(StateDb.copyMark) != null;

  /// Nothing of the copy is under way any more.
  void settleCopy() {
    if (isCopy) meta.write(StateDb.copyMark, null);
  }

  /// Runs any statement, so that a test can make the database fail. Nobody else
  /// can open the file meanwhile.
  @visibleForTesting
  void execute(String sql) => _db.run(sql);

  /// How SQLite carries out each statement used so far, by its text.
  @visibleForTesting
  Map<String, List<String>> get queryPlans => _db.queryPlans;

  /// Deletes records that only serve to recognise retries or to look back, once
  /// they are old. Conversations are never deleted.
  void prune(DateTime now) => transaction(() {
    receipts.prune(before: now.subtract(const Duration(days: 7)));
    admissions.prune(before: now.subtract(const Duration(days: 30)));
    deliveries.prune(before: now.subtract(const Duration(days: 30)));
    cron.prune(before: now.subtract(const Duration(days: 90)));
    cronEvents.prune(before: now.subtract(const Duration(days: 14)));
    sessions.prunePrompts();
  });

  void close() {
    try {
      _db.optimize();
    } on Object catch (error, stack) {
      // On a full phone the file must be closed all the same, or nobody could
      // open it again before the process ends.
      _log.warning('The statistics could not be refreshed', error, stack);
    } finally {
      _db.close();
    }
  }
}
