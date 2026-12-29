import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show
        Ask,
        ChatFeed,
        ChatFeedState,
        ChatFilter,
        ChatHandle,
        ChatRef,
        ChatSummary,
        Fleet,
        Machine,
        MachineKind;
import 'package:fc_native/fc_native.dart'
    show NativeException, NativeNotices, RunPhase, RunSpec;
import 'package:logging/logging.dart';

import 'notice_load.dart';
import 'notice_maker.dart';
import 'run_step.dart';
import 'work_pill.dart';

final Logger _log = Logger('host.runs');

/// Shows what agents of this phone are doing while the user does something else:
/// a notification on Android, a Live Activity on iOS.
///
/// iOS lets an app start one only while it is on the screen, so it appears as
/// soon as a task takes a while. Android shows it when the user leaves, and in a
/// pill above the other apps as soon as it takes a while.
final class RunDisplay {
  RunDisplay(
    this._native,
    this._maker, {
    required this._isAndroid,
    required this._isForeground,
    required this._showsContent,
    required this._onStep,
    required this._now,
    this._pill,
  });

  /// A short answer needs none.
  static const Duration patience = Duration(seconds: 4);

  /// The system shows no more than about one change per second.
  static const Duration pace = Duration(seconds: 1);

  /// How long iOS shows the end. On Android the answer has a notification.
  static const Duration linger = Duration(minutes: 1);
  static const int _most = 3;

  final NativeNotices _native;
  final NoticeMaker _maker;
  final bool _isAndroid;
  final bool Function() _isForeground;
  final bool Function() _showsContent;

  /// Keeps the time that iOS has given for the work.
  final void Function(RunStep step) _onStep;
  final DateTime Function() _now;

  /// Null on iOS, which lets nobody draw above other apps.
  final PillDisplay? _pill;
  StreamSubscription<Object?>? _swipes;

  /// The run that the pill shows. Others wait until it ends.
  _Run? _onPill;

  /// When the work began whose pill the user swiped away. It stays away, also
  /// when they were in the app meanwhile.
  final Map<ChatRef, DateTime> _swept = {};
  Machine? _phone;
  bool _isBusy = false;
  ChatFeed? _feed;
  StreamSubscription<Object?>? _news;
  StreamSubscription<Object?>? _asks;
  final Map<ChatRef, _Run> _runs = {};

  /// The chats whose agents were working when the list was last read. An agent
  /// that waits for the user is still among them, but holds no lease.
  Set<ChatRef> _running = const {};

  /// Swiped away. They stay away until the agent is done.
  final Set<ChatRef> _hidden = {};
  Future<void> _last = Future.value();

  /// Removes what a process that was killed has left.
  void clear() {
    _send(_native.clearRuns);
    _pill?.hide();
    _swipes ??= _pill?.listen(_pillHidden);
  }

  void attach(Fleet fleet) {
    _phone = fleet.machines.value
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull;
    review();
  }

  /// Whether an agent of this phone works at all. While none does, nothing is
  /// watched.
  set isBusy(bool value) {
    if (value == _isBusy) return;
    _isBusy = value;
    review();
  }

  /// The user came or went.
  void review() {
    final phone = _phone;
    final isWanted =
        phone != null &&
        (_isBusy || _running.isNotEmpty) &&
        (!_isAndroid || !_isForeground());
    if (!isWanted) return _stop();
    if (_feed case final feed?) {
      // Those iOS did not accept from the background have another chance.
      if (!_isAndroid && _isForeground()) {
        _runs.removeWhere((_, run) => run.isClosed);
        _look(phone, feed.state.value);
      }
      return;
    }
    final feed = _feed = phone.chats(const ChatFilter());
    _news = feed.state.changes.listen((state) => _look(phone, state));
    _asks = phone.asks.changes.listen((_) {
      for (final run in _runs.values) {
        run.changed();
      }
    });
    _look(phone, feed.state.value);
  }

  /// The user swiped the notification away. The pill goes on, as long as it can
  /// be seen.
  void hidden(String runId) {
    final run = _runOf(runId);
    if (run == null) return;
    run.hasNotice = false;
    if (run.isPillGone || !(_pill?.isWanted ?? false)) _hide(run);
  }

  void _pillHidden(String runId) {
    final run = _runOf(runId);
    if (run == null) return;
    run.isPillGone = true;
    _swept[run.ref] = run.startedAt;
    _leavePill(run);
    if (!run.hasNotice) _hide(run);
  }

  _Run? _runOf(String id) =>
      _runs.values.where((run) => run.id == id).firstOrNull;

  void _hide(_Run run) {
    _hidden.add(run.ref);
    _runs.remove(run.ref);
    run.close();
    _leavePill(run);
  }

  /// The pill is free for the next one that has worked for a while.
  void _leavePill(_Run run) {
    if (_onPill != run) return;
    _onPill = null;
    _runs.values
        .where((run) => run.isLong && !run.isPillGone && !run.isClosed)
        .firstOrNull
        ?.changed();
  }

  Future<void> close() async {
    _stop();
    unawaited(_swipes?.cancel());
    await _last;
    await _pill?.settled;
  }

  void _stop() {
    unawaited(_news?.cancel());
    unawaited(_asks?.cancel());
    _feed?.close();
    _news = _asks = null;
    _feed = null;
    _running = const {};
    _hidden.clear();
    final runs = _runs.values.toList();
    _runs.clear();
    runs.forEach(_end);
  }

  void _look(Machine phone, ChatFeedState state) {
    final running = _running = {
      for (final ChatSummary(:ref, :isRunning) in state.chats)
        if (isRunning) ref,
    };
    _hidden.removeWhere((ref) => !running.contains(ref));
    for (final ref in _runs.keys.toList()) {
      if (!running.contains(ref)) _end(_runs.remove(ref)!);
    }
    if (!_isBusy && running.isEmpty) return _stop();
    for (final ref in running) {
      if (_runs.length == _most) break;
      if (_runs.containsKey(ref) || _hidden.contains(ref)) continue;
      _runs[ref] = _Run(
        this,
        phone,
        ref,
        after: _isAndroid ? Duration.zero : patience,
      );
    }
  }

  void _end(_Run run) {
    final shown = run.shown;
    final last = shown == null ? null : run.read(isRunning: false);
    run.close();
    if (shown == null || last == null) return;
    final spec = _specOf(run, last, null);
    if (_onPill == run) {
      // In the app the user sees how it ended.
      _isForeground() ? _pill?.hide() : _pill?.end(spec, last);
      _leavePill(run);
    }
    // On Android it only makes room for the answer, and when the user is back,
    // the screen shows everything.
    _send(
      () => _native.endRun(spec, linger: _isAndroid ? Duration.zero : linger),
    );
  }

  void _show(_Run run) {
    final ask = _phone?.asks.value
        .where((ask) => ask.chat == run.ref)
        .firstOrNull;
    final step = run.read(isRunning: true, ask: ask);
    _onStep(step);
    final spec = _specOf(run, step, ask);
    _showPill(run, spec, step);
    if (!run.hasNotice) return;
    final content = (
      spec.title,
      spec.step,
      spec.phase,
      spec.stepsDone,
      spec.stepsTotal,
    );
    if (content == run.shown) return;
    run.shown = content;
    _send(() async {
      if (run.isClosed || !run.hasNotice) return;
      if (await _native.showRun(spec)) return;
      run.hasNotice = false;
      // Nobody can see it, now or later.
      if (run.isPillGone || !(await _pill?.mayShow() ?? false)) run.close();
    });
  }

  void _showPill(_Run run, RunSpec spec, RunStep step) {
    final pill = _pill;
    if (pill == null || !pill.isWanted || run.isPillGone) return;
    if (!run.isLong) return run.waitForPill(patience);
    if (_swept[run.ref] == run.startedAt) {
      run.isPillGone = true;
      return;
    }
    if ((_onPill ??= run) == run) pill.show(spec, step);
  }

  RunSpec _specOf(_Run run, RunStep step, Ask? ask) {
    final face = _maker.faces.of(run.ref.machineId, run.ref.agentId);
    final words = _maker.words;
    final isOpen = _showsContent();
    return RunSpec(
      id: run.id,
      agent: face.agent,
      orbColors: face.orb,
      title: isOpen ? step.title : words.appWorking(face.name),
      step: switch (step.phase) {
        RunPhase.needsYou when ask != null && isOpen =>
          _maker.asks.textOf(ask, face.name).title,
        RunPhase.needsYou => words.noticeWaits(face.name),
        RunPhase.done => words.noticeRunDone,
        RunPhase.failed => words.noticeRunFailed,
        RunPhase.working => isOpen ? step.step : '',
      },
      phase: step.phase,
      startedAtMillis: run.startedAt.millisecondsSinceEpoch,
      stepsDone: step.done,
      stepsTotal: step.total,
      // A question is answered in its own notification, which shows all of it.
      buttons: [if (step.phase == RunPhase.working) _maker.stopButton],
      payload: NoticeLoad(
        place: NoticeLoad.placeOfChat(run.ref),
        chat: run.ref,
      ).encode(),
      tint: face.tint,
    );
  }

  void _send(Future<void> Function() call) => _last = _last.then((_) async {
    try {
      await call();
    } on NativeException catch (error) {
      _log.info('A run could not be shown: $error');
    }
  });
}

/// One chat whose agent is working.
final class _Run {
  _Run(this._display, this._machine, this.ref, {required Duration after})
    : _seenAt = _display._now() {
    _timer = Timer(after, _begin);
  }

  final RunDisplay _display;
  final Machine _machine;
  final ChatRef ref;
  final DateTime _seenAt;

  /// Another one each time: what was swiped away stays away under its id.
  late final String id =
      'run:${ref.agentId}:${ref.chatId}:${_seenAt.millisecondsSinceEpoch}';
  ChatHandle? _chat;
  StreamSubscription<Object?>? _changes;
  Timer? _timer;
  bool _isDirty = false;
  bool isClosed = false;

  /// False when the user swiped it away or wants no notifications.
  bool hasNotice = true;

  /// The user swiped it away.
  bool isPillGone = false;

  /// It takes longer than an answer that is there in a moment.
  bool isLong = false;
  Timer? _patience;

  /// What was shown last. Null while nothing is.
  Object? shown;

  DateTime get startedAt => _chat?.details.value.runningSince ?? _seenAt;

  void _begin() {
    final chat = _chat = _machine.openChat(ref.agentId, ref.chatId);
    _changes = chat.timeline.changes.listen((_) => changed());
    _timer = null;
    changed();
  }

  /// Nothing may change for minutes, so the pill does not wait for that.
  void waitForPill(Duration patience) {
    if (_patience != null) return;
    final left = patience - _display._now().difference(startedAt);
    _patience = Timer(left.isNegative ? Duration.zero : left, () {
      isLong = true;
      changed();
    });
  }

  RunStep read({required bool isRunning, Ask? ask}) {
    final chat = _chat!;
    return RunStep.of(
      chat.timeline.value,
      chat.details.value,
      _display._maker.words,
      isRunning: isRunning,
      ask: ask,
    );
  }

  /// Shows the change at once, and what follows together after a moment.
  void changed() {
    if (_chat == null || isClosed) return;
    if (_timer != null) {
      _isDirty = true;
      return;
    }
    _display._show(this);
    _timer = Timer(RunDisplay.pace, () {
      _timer = null;
      if (!_isDirty) return;
      _isDirty = false;
      changed();
    });
  }

  void close() {
    isClosed = true;
    _timer?.cancel();
    _patience?.cancel();
    unawaited(_changes?.cancel());
    _chat?.close();
  }
}
