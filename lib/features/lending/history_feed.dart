import 'dart:async';

import 'package:fc_client/fc_client.dart' show Trouble;
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/foundation.dart';

import '../../app/parts/attempt.dart';

/// The history of lending as a page shows it: a part of it, filtered, with
/// earlier parts on demand and new entries on top.
final class HistoryFeed extends ChangeNotifier {
  HistoryFeed(this._history, {this._only, this.page = 50}) {
    _added = _history.added.listen(_add);
    unawaited(load());
  }

  final LendingHistory _history;

  /// How many entries are read at once.
  final int page;

  late final StreamSubscription<LendingEntry> _added;
  int _run = 0;
  bool _isGone = false;

  /// Null while they are being read for the first time.
  List<LendingEntry>? get entries => _entries;
  List<LendingEntry>? _entries;

  /// Whose entries are shown. Null for all.
  Borrower? get only => _only;
  Borrower? _only;

  /// Whether there may be earlier ones.
  bool get hasMore => _hasMore;
  bool _hasMore = false;

  /// Whether entries are being read. Those shown stay meanwhile.
  bool get isReading => _isReading;
  bool _isReading = false;

  /// Why the last attempt to read failed. Those shown stay.
  Trouble? get trouble => _trouble;
  Trouble? _trouble;

  /// Reads the newest entries again.
  Future<void> load() => _read(more: false);

  /// Reads what came before the oldest shown.
  Future<void> more() => _read(more: true);

  Future<void> show(Borrower? borrower) {
    _only = borrower;
    _entries = null;
    _hasMore = false;
    return load();
  }

  Future<void> clear() async {
    await _history.clear();
    _entries = const [];
    _hasMore = false;
    await load();
  }

  Future<void> _read({required bool more}) async {
    // Those before the last one shown are on their way already.
    if (more && _isReading) return;
    final run = ++_run;
    _trouble = null;
    _isReading = true;
    // Not at once for the first read, which is started while pages are built.
    if (run > 1) notifyListeners();
    try {
      final found = await _history.read(
        machineId: _only?.machineId,
        agentId: _only?.agentId,
        before: more ? _entries?.lastOrNull?.id : null,
        limit: page,
      );
      // Another filter or a later read has taken over.
      if (run != _run || _isGone) return;
      _entries = [if (more) ...?_entries, ...found];
      _hasMore = found.length == page;
    } on Exception catch (error, trace) {
      if (run != _run || _isGone) return;
      _trouble = troubleOf(error, trace);
    }
    _isReading = false;
    notifyListeners();
  }

  void _add(LendingEntry entry) {
    final entries = _entries;
    final only = _only;
    if (entries == null || (only != null && entry.request.borrower != only)) {
      return;
    }
    _entries = [entry, ...entries];
    notifyListeners();
  }

  @override
  void dispose() {
    _isGone = true;
    unawaited(_added.cancel());
    super.dispose();
  }
}
