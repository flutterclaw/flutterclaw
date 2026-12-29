import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/live.dart';
import '../api/trouble.dart';
import '../ports/outbox.dart';
import '../store/client_db.dart';
import '../store/kept_files.dart';
import 'chat_queue.dart';
import 'courier.dart';
import 'outbox_files.dart';
import 'outbox_overview.dart';
import 'outbox_store.dart';
import 'parcel.dart';

final Logger _log = Logger('fc.client.outbox');

/// [Outbox] in `client.db`, with copies of files next to it.
///
/// The messages of a chat are sent one after the other, those of different
/// chats at the same time. When one cannot be sent, the later ones of its chat
/// wait.
final class SqliteOutbox implements Outbox {
  /// [onBorn] is told when a chat that began here got its real ref, [onWork]
  /// when the user wants something to be sent to a machine.
  SqliteOutbox(
    ClientDb db, {
    required KeptFiles files,
    this._clock = const SystemClock(),
    this._onBorn,
    this._onWork,
    RetryBackoff? backoff,
  }) : _store = OutboxStore(db, files),
       _files = OutboxFiles(files),
       _kept = files,
       _backoff =
           backoff ??
           RetryBackoff(
             base: const Duration(seconds: 1),
             cap: const Duration(minutes: 1),
           ) {
    _kept.addOwner(_uses);
    _load();
  }

  final OutboxStore _store;
  final KeptFiles _kept;
  final OutboxFiles _files;
  final Clock _clock;
  final RetryBackoff _backoff;
  final void Function(ChatRef temporary, ChatRef real)? _onBorn;
  final void Function(String machineId)? _onWork;

  /// By every ref a chat has or had.
  final Map<ChatRef, ChatQueue> _queues = {};
  final Map<String, Courier> _couriers = {};
  late final OutboxOverview _overview = OutboxOverview(_queues);
  final Set<String> _forgotten = {};
  bool _isClosed = false;

  /// Copies that drafts referred to when this began to tidy up.
  Set<String> _drafts = const {};

  /// Machines with a message that does not wait for the user.
  Live<Set<String>> get machinesWithWork => _overview.machinesWithWork;

  /// Whether something is on its way to the machine at this moment.
  bool isSendingTo(String machineId) =>
      _overview.of(machineId).any((q) => q.isMoving);

  void _load() {
    for (final birth in _store.births(_clock.now())) {
      final queue = ChatQueue(birth.ref, birth: birth);
      _queues[birth.temporary] = queue;
      _queues[birth.ref] = queue;
    }
    for (final (chat, parcel) in _store.parcels()) {
      _queue(chat).parcels.add(parcel);
    }
    expire();
    for (final queue in _queues.values.toSet()) {
      for (final parcel in queue.parcels) {
        _keep(queue, parcel);
      }
      queue.publish();
    }
    _overview.review();
    unawaited(_tidyUp());
  }

  Future<void> _tidyUp() async {
    // Not while the app starts.
    await Future<void>.delayed(Duration.zero);
    if (_isClosed) return;
    try {
      _drafts = _store.copiesInDrafts();
    } on SqliteException catch (error) {
      _log.warning('Cannot tidy up (${error.extendedResultCode})');
      return;
    }
    // The next outbox knows better then.
    await _kept.sweep(isOver: () => _isClosed);
    _drafts = const {};
  }

  bool _uses(String copy) =>
      _drafts.contains(copy) ||
      _queues.values.any(
        (queue) => queue.parcels.any(
          (parcel) => parcel.files.any((file) => file.copy == copy),
        ),
      );

  ChatQueue _queue(ChatRef chat) =>
      _queues.putIfAbsent(chat, () => ChatQueue(chat));

  @override
  Live<List<Outgoing>> of(ChatRef chat) => _queue(chat).outgoing;

  @override
  Live<ChatRef> refOf(ChatRef chat) => _queue(chat).refLive;

  @override
  Live<List<ChatRef>> unborn(String machineId) => _overview.unborn(machineId);

  @override
  Outgoing add(ChatRef chat, ChatMessage message, {required SendMode mode}) {
    final queue = _queue(chat);
    Birth? birth;
    if (queue.birth == null && chat.chatId.startsWith(unbornPrefix)) {
      birth = queue.birth = Birth(temporary: chat, requestId: newUuid());
    }
    final now = _clock.now();
    final parcel = Parcel(
      id: newUuid(),
      text: message.text,
      mode: mode,
      createdAt: now,
      wantedAt: now,
      files: message.files.map(_files.pack).toList(),
      isShared: message.isShared,
    );
    queue.parcels.add(parcel);
    _save(queue, parcel, birth);
    _keep(queue, parcel);
    // In the same turn as the caller, so that the message is never shown as
    // waiting when it is not.
    _serve(queue);
    queue.publish();
    _overview.review();
    _askForWork(queue);
    return queue.outgoing.value.last;
  }

  void _save(ChatQueue queue, Parcel parcel, Birth? birth) {
    if (_forgotten.contains(queue.ref.machineId)) {
      parcel
        ..isSaved = false
        ..trouble = const Trouble(
          TroubleKind.notFound,
          detail: 'The machine was removed',
        );
      return;
    }
    try {
      _store.add(queue.ref, parcel, birth: birth ?? queue.birth);
      parcel
        ..isSaved = true
        ..trouble = null;
    } on SqliteException catch (error) {
      _log.severe('Cannot keep a message (${error.extendedResultCode})');
      parcel
        ..isSaved = false
        ..trouble = Trouble(
          TroubleKind.broken,
          detail: 'Cannot be written on this phone (${error.message})',
        );
    }
  }

  /// Begins at once, because the originals may not be there for long.
  void _keep(ChatQueue queue, Parcel parcel) {
    if (parcel.trouble != null) return;
    _files
        .keep(parcel, (position) => _store.saveFile(parcel, position))
        .then(
          (_) {},
          onError: (Object error, StackTrace stack) {
            if (_isClosed || parcel.isGone || parcel.trouble != null) return;
            final isKnown = error is Trouble;
            if (!isKnown) _log.severe('Copying failed', null, stack);
            Courier.writeRefusal(
              _store,
              parcel,
              isKnown
                  ? error
                  : Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
            );
            queue.publish();
            _overview.review();
          },
        )
        .ignore();
  }

  void _serve(ChatQueue queue) {
    final courier = _couriers[queue.ref.machineId];
    if (courier != null && queue.hasWork) unawaited(courier.serve(queue));
  }

  @override
  void resend(String id) {
    final (queue, parcel) = _find(id) ?? (null, null);
    if (queue == null || parcel == null) return;
    if (parcel.trouble case final trouble?) {
      final agreed = parcel.agreedTo;
      parcel
        ..wantedAt = _clock.now()
        // An answer is for one question. What was asked in between is a new one.
        ..agreedTo = trouble.question ?? agreed;
      if (!parcel.isSaved) {
        _save(queue, parcel, null);
      } else {
        parcel.trouble = null;
        try {
          _store.saveState(parcel);
        } on SqliteException catch (error) {
          _log.warning('Cannot resend (${error.extendedResultCode})');
          parcel
            ..trouble = trouble
            ..agreedTo = agreed;
        }
      }
      _keep(queue, parcel);
    }
    queue.pause?.cancel('The user does not want to wait');
    _serve(queue);
    queue.publish();
    _overview.review();
    _askForWork(queue);
  }

  void _askForWork(ChatQueue queue) {
    if (queue.hasWork) _onWork?.call(queue.ref.machineId);
  }

  (ChatQueue, Parcel)? _find(String id) {
    for (final queue in _queues.values) {
      final parcel = queue.parcels.firstWhereOrNull((p) => p.id == id);
      if (parcel != null) return (queue, parcel);
    }
    return null;
  }

  @override
  Future<ChatMessage?> takeBack(String id) async {
    final (queue, parcel) = _find(id) ?? (null, null);
    if (queue == null || parcel == null) return null;
    if (parcel.mayHaveLeft && parcel.trouble == null) return null;
    final files = _files.handBack(parcel);
    _drop(queue, [parcel]);
    return ChatMessage(
      text: parcel.text,
      files: files,
      isShared: parcel.isShared,
    );
  }

  void _drop(ChatQueue queue, List<Parcel> parcels) {
    try {
      _store.remove(parcels);
    } on SqliteException catch (error) {
      throw Trouble(TroubleKind.broken, detail: error.message);
    }
    final wasFirst = parcels.contains(queue.head);
    for (final parcel in parcels) {
      parcel.isGone = true;
      queue.parcels.remove(parcel);
      parcel.work?.cancel('Taken back');
    }
    if (wasFirst) queue.pause?.cancel('Another message is the first one');
    _serve(queue);
    queue.publish();
    _overview.review();
  }

  @override
  void attach(String machineId, ChatSender sender) {
    detach(machineId);
    if (_forgotten.contains(machineId)) return;
    expire();
    final courier = _couriers[machineId] = Courier(
      sender,
      store: _store,
      files: _files,
      clock: _clock,
      backoff: _backoff,
      onBorn: _born,
      onChange: (_) => _overview.review(),
    );
    _overview.of(machineId).forEach(courier.serve);
  }

  void _born(ChatQueue queue) {
    final birth = queue.birth!;
    // Somebody may have opened the chat by its real id a moment ago.
    final stranger = _queues[birth.ref];
    if (stranger != null && stranger != queue) {
      final moved = stranger.parcels.toList();
      stranger.parcels.clear();
      queue.parcels.addAll(moved);
      queue.twin = stranger;
      for (final parcel in moved) {
        parcel.work?.cancel('It continues in the other queue');
      }
      stranger.pause?.cancel('It continues in the other queue');
    }
    _queues[birth.ref] = queue;
    _onBorn?.call(birth.temporary, birth.ref);
    _overview.review();
  }

  @override
  void detach(String machineId) {
    _couriers.remove(machineId)?.close();
    for (final queue in _overview.of(machineId)) {
      queue
        ..isServed = false
        ..pause = null
        ..publish();
    }
  }

  /// Asks the user about messages that have waited for too long. To be called
  /// when the app comes to the screen; everything else happens by itself.
  void expire() {
    final now = _clock.now();
    for (final queue in _queues.values.toSet()) {
      for (final parcel in queue.parcels) {
        if (parcel.trouble != null || parcel.work != null) continue;
        if (!Courier.isTooOld(parcel, now)) continue;
        Courier.writeRefusal(_store, parcel, Courier.tooOld);
      }
      queue.publish();
    }
    _overview.review();
  }

  /// The chat was deleted: nobody can see its messages any more.
  void forgetChat(ChatRef chat) {
    final queue = _queues[chat];
    if (queue == null || queue.parcels.isEmpty) return;
    final gone = queue.parcels.toList();
    _drop(queue, gone);
    unawaited(_files.discard(gone));
  }

  @override
  void forgetMachine(String machineId) {
    detach(machineId);
    _forgotten.add(machineId);
    final gone = <Parcel>[];
    for (final queue in _overview.of(machineId)) {
      gone.addAll(queue.parcels);
      for (final parcel in queue.parcels) {
        parcel.isGone = true;
      }
      queue
        ..parcels.clear()
        ..publish()
        ..close();
    }
    _queues.removeWhere((ref, _) => ref.machineId == machineId);
    _store.removeMachine(machineId);
    _overview.forgetMachine(machineId);
    unawaited(_files.discard(gone));
  }

  /// Ends what [forgetMachine] began, for another machine with the same id.
  void meet(String machineId) => _forgotten.remove(machineId);

  void close() {
    _isClosed = true;
    for (final courier in _couriers.values) {
      courier.close();
    }
    _couriers.clear();
    for (final queue in _queues.values.toSet()) {
      queue.close();
    }
    _overview.close();
  }
}
