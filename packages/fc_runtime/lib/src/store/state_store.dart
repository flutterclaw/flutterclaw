import 'admission_store.dart';
import 'codec.dart';
import 'ledger_store.dart';
import 'message_store.dart';
import 'session_store.dart';
import 'state_db.dart';
import 'subagent_store.dart';

/// Everything the runtime keeps in `state.db`, one object per concern.
///
/// All calls are synchronous. Group calls that belong together in
/// [transaction]; nothing may be awaited inside.
final class StateStore {
  StateStore._(this._db, StoreCodec codec)
    : sessions = SessionStore(_db, codec),
      messages = MessageStore(_db, codec),
      admissions = AdmissionStore(_db, codec),
      receipts = ReceiptStore(_db),
      subagents = SubagentStore(_db),
      deliveries = DeliveryStore(_db, codec),
      cron = CronStore(_db),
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

  final StateDb _db;

  final SessionStore sessions;
  final MessageStore messages;
  final AdmissionStore admissions;
  final ReceiptStore receipts;
  final SubagentStore subagents;
  final DeliveryStore deliveries;
  final CronStore cron;
  final RuleStore rules;
  final UsageStore usage;
  final AttachmentStore attachments;
  final MetaStore meta;

  /// Where a damaged database was moved to when this one was opened.
  String? get quarantinedPath => _db.quarantinedPath;

  /// Runs [body] atomically: all of its writes are kept, or none.
  T transaction<T>(T Function() body) => _db.transaction(body);

  void checkpoint() => _db.checkpoint();

  /// Deletes records that only serve to recognise retries or to look back, once
  /// they are old. Conversations are never deleted.
  void prune(DateTime now) => transaction(() {
    receipts.prune(before: now.subtract(const Duration(days: 7)));
    admissions.prune(before: now.subtract(const Duration(days: 30)));
    deliveries.prune(before: now.subtract(const Duration(days: 30)));
    cron.prune(before: now.subtract(const Duration(days: 90)));
  });

  void close() {
    _db
      ..optimize()
      ..close();
  }
}
