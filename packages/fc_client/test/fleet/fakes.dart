import 'dart:async';

import 'package:fc_client/src/ports/key_store.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_core/fc_core.dart';

import '../support/api.dart';

/// A keychain, which can be broken.
final class FakeKeyStore implements KeyStore {
  final Map<String, String> entries = {};
  bool isBroken = false;

  void _check() {
    if (isBroken) throw const FormatException('The keychain is locked');
  }

  @override
  Future<String?> read(String name) async {
    _check();
    return entries[name];
  }

  @override
  Future<void> write(String name, String value) async {
    _check();
    entries[name] = value;
  }

  @override
  Future<void> delete(String name) async {
    _check();
    entries.remove(name);
  }
}

/// A machine that does what a test says, and writes down what it was told.
final class FakeMachine implements ManagedMachine {
  FakeMachine(this.record, [this._context]);

  final MachineRecord record;
  final MachineContext? _context;

  MachineContext get context => _context!;

  /// `wake`, `rest`, `signOut`, …, in order.
  final List<String> calls = [];
  final LiveValue<List<Ask>> askList = LiveValue(const []);
  final List<ChatFeed> feeds = [];
  final List<FakeSignIn> signIns = [];
  ChatFeed Function()? nextFeed;
  Completer<void>? holdsSignOut;
  Exception? signOutError;
  bool isAwake = false;
  String? givenName;
  bool _isBusy = false;

  @override
  String get id => record.id;

  @override
  MachineKind get kind => record.kind;

  @override
  final LiveValue<MachineLink> link = LiveValue(const LinkResting());

  /// What [hasAnyOf] says, and what it was asked for.
  bool? hasChats;
  List<ChatRef> lookedFor = const [];

  @override
  Future<bool?> hasAnyOf(List<ChatRef> chats) async {
    lookedFor = chats;
    return hasChats;
  }

  @override
  Future<String?> get pinnedCertificate async => null;

  @override
  Live<List<Ask>> get asks => askList;

  @override
  bool get isBusy => _isBusy;

  set isBusy(bool value) {
    _isBusy = value;
    if (!value) context.busyChanged();
  }

  @override
  void wake() {
    isAwake = true;
    calls.add('wake');
  }

  @override
  Future<void> rest() async {
    isAwake = false;
    calls.add('rest');
  }

  @override
  set isForeground(bool value) => calls.add(value ? 'front' : 'back');

  @override
  void networkChanged({required bool isOnline}) =>
      calls.add(isOnline ? 'online' : 'offline');

  @override
  set name(String value) => givenName = value;

  @override
  SignIn signIn(SignInWay way, {String? key, OpenBrowser? openBrowser}) {
    final signIn = FakeSignIn(way, key);
    signIns.add(signIn);
    return signIn;
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    await holdsSignOut?.future;
    if (signOutError case final error?) throw error;
  }

  @override
  Stream<Checkup> examine() =>
      Stream.value(const Checkup(steps: {}, isDone: true));

  @override
  Future<void> close() async => calls.add('close');

  @override
  ChatFeed chats(ChatFilter filter) {
    final feed = nextFeed?.call() ?? FakeFeed(const []);
    feeds.add(feed);
    return feed;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class FakeSignIn implements SignIn {
  FakeSignIn(this.way, this.key);

  final SignInWay way;
  final String? key;
  final LiveValue<SignInState> live = LiveValue(const SignInConnecting());
  bool isCancelled = false;

  @override
  Live<SignInState> get state => live;

  @override
  void cancel() => isCancelled = true;
}

/// The chats of one machine, loaded in pages.
final class FakeFeed implements ChatFeed {
  FakeFeed(this.all, {this.pageSize = 3, int? loaded})
    : _loaded = loaded ?? pageSize {
    show();
  }

  /// In the right order.
  List<ChatSummary> all;
  final int pageSize;
  int _loaded;
  int loads = 0;
  bool isClosed = false;
  Trouble? trouble;
  final LiveValue<ChatFeedState> live = LiveValue(const ChatFeedState());

  /// Set to make [loadMore] wait.
  Completer<void>? holds;

  void show({bool isFromCache = false, bool isLoading = false}) {
    live.value = ChatFeedState(
      chats: List.unmodifiable(all.take(_loaded)),
      hasMore: _loaded < all.length,
      isLoading: isLoading,
      isFromCache: isFromCache,
      trouble: trouble,
    );
  }

  /// Starts over, as after a new connection.
  void restart() {
    _loaded = pageSize;
    show();
  }

  @override
  Live<ChatFeedState> get state => live;

  @override
  Future<void> loadMore() async {
    loads++;
    show(isLoading: true);
    await holds?.future;
    await null;
    if (isClosed) return;
    if (trouble == null) _loaded += pageSize;
    show();
  }

  @override
  Future<void> refresh() async => show();

  @override
  void close() => isClosed = true;
}

/// Timers that run when the clock of the test does.
final class FakeTimers {
  FakeTimers(this.clock);

  final ManualClock clock;
  final List<FakeTimer> _timers = [];

  Timer start(Duration duration, void Function() action) {
    final timer = FakeTimer._(clock.elapsed() + duration, action);
    _timers.add(timer);
    return timer;
  }

  int get active => _timers.where((timer) => timer.isActive).length;

  /// Lets [duration] pass, with every timer at its moment.
  void pass(Duration duration) {
    final end = clock.elapsed() + duration;
    while (true) {
      final due =
          _timers.where((timer) => timer.isActive && timer._at <= end).toList()
            ..sort((a, b) => a._at.compareTo(b._at));
      if (due.isEmpty) break;
      final timer = due.first;
      if (timer._at > clock.elapsed()) {
        clock.advance(timer._at - clock.elapsed());
      }
      timer.isActive = false;
      timer._action();
    }
    clock.advance(end - clock.elapsed());
    _timers.removeWhere((timer) => !timer.isActive);
  }
}

final class FakeTimer implements Timer {
  FakeTimer._(this._at, this._action);

  final Duration _at;
  final void Function() _action;

  @override
  bool isActive = true;

  @override
  int get tick => isActive ? 0 : 1;

  @override
  void cancel() => isActive = false;
}
