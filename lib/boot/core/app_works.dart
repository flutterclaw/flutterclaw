import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:fc_client/fc_client.dart'
    show ChatRef, LiveValue, phoneMachineId;
import 'package:fc_design/fc_design.dart' show showFcAlert;
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart' show PhoneAbility;
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:logging/logging.dart';

import '../../app/look/outage.dart';
import '../../app/navigation/place.dart' show ChatSpot;
import '../../app/services/outside.dart' show Outage, OutageReason;
import '../../host/kept_events.dart';
import '../../host/notices/notice_center.dart' show AppNews;
import '../../local/this_phone.dart' show ChannelView, PhoneBroken;
import '../../words/words.dart' show When;
import '../errors/start_guard.dart';
import '../launch/agent_finder.dart';
import '../launch/launch_desk.dart';
import '../launch/request_desk.dart';
import '../life/app_life.dart';
import '../life/messenger_news.dart';
import '../life/network_watch.dart';
import '../life/outage_news.dart';
import '../life/reachability.dart';
import '../life/recovery.dart';
import '../network/announcer.dart';
import '../surfaces/surface_maker.dart';
import '../surfaces/surfaces.dart';
import '../window/stay_on.dart';
import 'app_core.dart';
import 'surroundings.dart';

final Logger _log = Logger('app.system');

/// What goes on between the app and the system the whole time: coming and going,
/// networks, what others ask of the app, and what the system shows for it.
final class AppWorks {
  AppWorks(this._core, this._around, this._guard);

  final AppCore _core;
  final Surroundings _around;
  final StartGuard _guard;
  final List<StreamSubscription<Object?>> _listening = [];

  NativeSystem get _system => _around.native.system;

  late final AgentFinder _finder = AgentFinder(
    fleet: _core.fleet,
    preferences: _core.preferences,
    phone: _core.phone.state,
  );

  /// Where the user wants to go.
  late final LaunchDesk launches = LaunchDesk(
    navigator: _core.navigator,
    fleet: _core.fleet,
    preferences: _core.preferences,
    finder: _finder,
    files: _core.parts.files,
    kept: _core.shared,
    unlocked: () => _core.lock.opened,
    tell: _tellOfShare,
  );

  late final RequestDesk _requests = RequestDesk(
    _system,
    fleet: _core.fleet,
    finder: _finder,
    isLocked: () => !_core.lock.isOpen,
    hold: _core.host.leases.hold,
    words: () => _core.host.words,
    onSent: _core.host.notifier.expectReply,
  );

  late final AppLife life = AppLife(
    isAndroid: _around.isAndroid,
    isVisible: isVisible,
    isServed: _core.host.isServed,
    isBusy: _core.host.isBusy,
    isInTalk: _core.parts.isInTalk,
    attend: _attend,
    suspend: _suspend,
    resume: _resume,
    hold: _core.host.leases.hold,
  );

  late final NetworkWatch _network = NetworkWatch(
    _core.host.system,
    onOnline: _core.fleet.networkChanged,
    onNetwork: () => unawaited(_core.phone.networkChanged()),
  );

  late final Reachability _reachability = Reachability(
    _core.phone,
    isAndroid: _around.isAndroid,
    words: () => _core.host.words,
    language: _core.preferences.language,
    isFullEdition: _core.parts.phone.abilities.contains(PhoneAbility.screen),
    setAvailability: (availability) => _core.host.availability = availability,
    setUpkeep: (upkeep) => _core.host.upkeep = upkeep,
    setText: (text) => _core.host.reachableText = text,
    setPaused: (isPaused) => _core.host.isPaused = isPaused,
  );

  late final Recovery _recovery = Recovery(
    state: _core.phone.state,
    isVisible: isVisible,
    guard: _guard,
    clock: _around.clock,
    isAndroid: _around.isAndroid,
    isTold: _core.preferences.flag('notices.toldStopped', or: false),
    restart: _core.phone.restart,
    tell: _tellStopped,
  );

  late final MessengerNews _messengers = MessengerNews(
    channels: _core.phone.channels.all,
    isVisible: isVisible,
    known: _core.preferences.text('notices.messengers'),
    tell: _tellOfMessenger,
    takeBack: (id) =>
        _core.host.notifier.takeBack(AppNews.messenger, about: id),
  );

  late final OutageNews _outages = OutageNews(
    outside: _core.parts.outside,
    isServed: _core.host.isServed,
    told: _core.preferences.text('notices.outage'),
    tell: _tellOfOutage,
  );

  late final Surfaces _surfaces = Surfaces(
    _system,
    fleet: _core.fleet,
    maker: SurfaceMaker(
      fleet: _core.fleet,
      preferences: _core.preferences,
      faces: _core.faces,
      showsContent: () => _core.showsContent.value,
      words: () => _core.host.words,
    ),
    waiting: _core.needs,
    also: [
      _core.phone.agents.all,
      _core.preferences.language,
      _core.preferences.lastAgent,
      _core.preferences.machine,
      _core.showsContent,
    ],
    isAndroid: _around.isAndroid,
  );

  late final Announcer _announcer = Announcer(
    _system,
    status: _core.phone.connections.status,
    name: _core.services.facts.deviceName,
  );

  late final LiveValue<bool> isVisible = LiveValue(
    _core.host.system.value?.isForeground ?? false,
  );

  /// What the system tells and nobody here needs, such as about the window. Kept
  /// for the first listener.
  Stream<SystemEvent> get others => _others.stream;
  final KeptEvents<SystemEvent> _others = KeptEvents();

  /// The chat in front of the user.
  ChatRef? _read;

  void start() {
    _follow(_core.host.system.changes, (status) {
      final wasVisible = isVisible.value;
      isVisible.value = status?.isForeground ?? false;
      // Whoever leaves the app may end it in the next moment.
      if (wasVisible && !isVisible.value) _guard.survived();
      _lookAtChat();
      unawaited(_findPictures());
    });
    unawaited(_findPictures());
    _core.navigator.addListener(_lookAtChat);
    _lookAtChat();
    _follow(_core.lock.state.changes, (_) {
      _lookAtChat();
      // The camera and other things need somebody who sees them.
      if (_core.lock.isOpen) _core.lookAgain();
    });
    _follow(_core.host.opened, launches.go);
    launches.start();
    _follow(_core.host.otherEvents, _hear);
    _follow(_core.phone.node.changes, (node) {
      if (node == null) return;
      life.agentsStarted();
      _core.fleet.find(phoneMachineId)?.retry();
    });
    _core.host.isTalking = _core.parts.isInTalk.value;
    _follow(
      _core.parts.isInTalk.changes,
      (isInTalk) => _core.host.isTalking = isInTalk,
    );
    _hideScreen(_core.preferences.privateScreen.value);
    _follow(_core.preferences.privateScreen.changes, _hideScreen);
    life.start();
    _network.start();
    _reachability.start();
    _recovery.start();
    _follow(_core.host.woken, (_) => _recovery.look());
    _messengers.start();
    _outages.start();
    _surfaces.start();
    _announcer.start();
  }

  void _follow<T>(Stream<T> news, void Function(T value) take) =>
      _listening.add(news.listen(take));

  void _lookAtChat() {
    final chat = switch (_core.navigator.place.front) {
      ChatSpot(:final chat) when isVisible.value && _core.lock.isOpen => chat,
      _ => null,
    };
    if (chat == _read) return;
    _read = chat;
    if (chat != null) _core.host.notifier.chatOpened(chat);
  }

  void _hear(SystemEvent event) {
    switch (event) {
      case Launched(:final launch):
        launches.take(launch);
      case Requested(:final request):
        unawaited(_requests.take(request));
      case MemoryLow(:final isCritical):
        _saveMemory(isCritical: isCritical);
      case PeerFound() || PeerLost() || DiscoveryDenied():
        _core.nearby.take(event);
      default:
        _others.add(event);
    }
  }

  /// Pictures are read again when they are needed, and idle machines connected
  /// again. Web pages of agents look after themselves.
  void _saveMemory({required bool isCritical}) {
    _log.info('Memory is low${isCritical ? ', critically' : ''}');
    final cache = PaintingBinding.instance.imageCache..clear();
    if (isCritical) cache.clearLiveImages();
    _core.fleet.saveMemory();
  }

  void _hideScreen(bool isPrivate) => unawaited(
    _system
        .setPrivateScreen(isPrivate)
        .onError<NativeException>(
          (error, _) => _log.warning('Not hidden: ${error.code.name}'),
        ),
  );

  void _attend({required bool isAttentive}) {
    // Machines ask at once what they may use of this phone.
    unawaited(
      _core.lending.whenComplete(() {
        if (!_isClosed) _core.fleet.isForeground = life.orders.isAttentive;
      }),
    );
    _surfaces.isAttentive = isAttentive;
    if (!isAttentive) return;
    _core.lookAgain();
    // The user may have made space, or unlocked the phone.
    if (_core.phone.state.value is PhoneBroken) unawaited(_resume());
  }

  bool _hasSought = false;

  /// Android gives what the camera took to the window that asked for it, and to
  /// the next one when the app was ended in the meantime.
  Future<void> _findPictures() async {
    if (_hasSought || !isVisible.value) return;
    _hasSought = true;
    final lost = await _core.parts.outside.lostPictures();
    if (lost != null && !_isClosed) launches.giveBack(lost.chat, lost.files);
  }

  void _tellOfShare(ShareNews news) {
    // Without a window there is nobody who has just shared something.
    final context = _core.navigator.state?.context;
    if (context == null || !context.mounted) return;
    final words = _core.host.words;
    final (title, text) = switch (news) {
      ShareNews.waits => (words.bootShareWaitsTitle, words.bootShareWaitsText),
      ShareNews.incomplete => (
        words.bootShareIncompleteTitle,
        words.bootShareIncompleteText,
      ),
    };
    unawaited(showFcAlert(context, title: title, message: text));
  }

  void _tellStopped() {
    final words = _core.host.words;
    if (_guard.isPaused) {
      return _core.host.notifier.tell(
        AppNews.paused,
        title: words.bootPausedTitle,
        text: words.bootPausedText,
      );
    }
    _core.host.notifier.tell(
      AppNews.stopped,
      title: words.noticeStopped,
      text: _around.isAndroid
          ? words.noticeStoppedRetryText
          : words.noticeStoppedText,
    );
  }

  void _tellOfMessenger(ChannelView channel) {
    final words = _core.host.words;
    _core.host.notifier.tell(
      AppNews.messenger,
      about: channel.id,
      title: words.noticeMessenger(channel.name),
      text: words.noticeMessengerText,
    );
  }

  void _tellOfOutage(Outage outage) {
    if (outage.reason case OutageReason.memory || OutageReason.system) {
      StayOn.wasEnded(_core.preferences, _around.now());
    }
    final words = _core.host.words;
    final when = When(
      words,
      _around.now(),
      is24Hours: PlatformDispatcher.instance.alwaysUse24HourFormat,
    );
    _core.host.notifier.tell(
      AppNews.outage,
      title: words.noticeOutage,
      text: wordsOfOutage(outage, words, when),
    );
  }

  Future<void> _suspend() async {
    // From now on the system can end the app without a word.
    _guard.survived();
    await _core.preferences.flush();
    await _core.phone.suspend();
  }

  Future<void> _resume() async {
    // They wait for the user, and not for the next look at the app.
    if (!_guard.isPaused) await _core.phone.resume();
  }

  bool _isClosed = false;

  Future<void> close() async {
    _isClosed = true;
    _core.navigator.removeListener(_lookAtChat);
    launches.close();
    await _announcer.close();
    await _surfaces.close();
    await _reachability.close();
    await _recovery.close();
    await _messengers.close();
    await _outages.close();
    await _network.close();
    await life.close();
    for (final subscription in _listening) {
      await subscription.cancel();
    }
    _others.close();
    isVisible.close();
  }
}
