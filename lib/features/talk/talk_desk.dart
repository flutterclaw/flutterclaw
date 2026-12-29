import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;

import '../../app/services/app_lock.dart';
import '../../app/services/app_services.dart';
import '../../app/services/call_line.dart';
import '../../app/services/speech.dart';
import '../../local/this_phone.dart' hide Live;
import '../settings/voice_preferences.dart';
import 'live_talk.dart';
import 'talk.dart';

final talkDeskProvider = Provider<TalkDesk>((ref) {
  final desk = TalkDesk(
    fleet: ref.read(fleetProvider),
    thisPhone: ref.read(thisPhoneProvider),
    speech: ref.read(speechProvider),
    line: ref.read(lineProvider),
    lock: ref.read(lockProvider),
    voice: VoicePreferences(ref.read(preferencesProvider)),
  );
  ref.onDispose(desk.close);
  return desk;
});

/// The conversation by voice that goes on now.
final class OngoingTalk {
  const OngoingTalk(this.machine, this.talk, {required this.asked});

  final Machine machine;
  final Talking talk;

  /// The chat it was begun for. A new one gets another name with the first word.
  final ChatRef asked;

  /// Where it is written down.
  ChatRef get chat => talk.chat.details.value.ref ?? asked;

  bool isIn(ChatRef ref) => ref == asked || ref == chat;
}

/// Holds the one conversation by voice, whatever page the user is on. It ends
/// when the user says so, begins another one, or removes its machine.
final class TalkDesk {
  TalkDesk({
    required this._fleet,
    required this._thisPhone,
    required this._speech,
    required this._line,
    required this._lock,
    required this._voice,
  });

  final Fleet _fleet;
  final ThisPhone _thisPhone;
  final Speech _speech;
  final CallLine _line;
  final AppLock _lock;
  final VoicePreferences _voice;

  final LiveValue<OngoingTalk?> _now = LiveValue(null);

  /// Null while nobody talks.
  Live<OngoingTalk?> get now => _now;

  /// The chat in which the user talks with this agent, or a new one for that.
  ChatRef chatWith({required String machineId, required String agentId}) {
    if (_now.value case final now?
        when now.asked.machineId == machineId && now.asked.agentId == agentId) {
      return now.chat;
    }
    return ChatRef.unborn(machineId: machineId, agentId: agentId);
  }

  final StreamController<void> _fallBacks = StreamController.broadcast();

  /// The phone recognizes speech and reads aloud, because a live call did not
  /// work.
  Stream<void> get fallBacks => _fallBacks.stream;

  final StreamController<({ChatRef from, ChatRef to})> _moves =
      StreamController.broadcast();

  /// A live call in a new chat has begun, and is written down in another one.
  Stream<({ChatRef from, ChatRef to})> get moves => _moves.stream;

  AppLifecycleListener? _life;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  bool _isHidden = false;
  bool _isTakingPicture = false;

  /// Talks with the agent of [chat], unless that goes on already. What the user
  /// said to somebody else and was not sent yet becomes a draft. [language] is
  /// that of the app. False if the machine is gone.
  bool begin(
    ChatRef chat, {
    required TalkWords Function(Machine machine) words,
    required String language,
  }) {
    if (_now.value?.isIn(chat) ?? false) return true;
    final machine = _fleet.find(chat.machineId);
    end();
    if (machine == null) return false;
    final said = words(machine);
    final isPhone = machine.kind == MachineKind.phone;
    _now.value = OngoingTalk(
      machine,
      isPhone
          ? _live(machine, chat, said, language)
          : _plain(machine, chat, said),
      asked: chat,
    );
    _isTakingPicture = false;
    _life = AppLifecycleListener(
      onHide: () => _look(isHidden: true),
      onShow: () => _look(isHidden: false),
    );
    _subscriptions
      ..add(_lock.state.changes.listen((_) => _look()))
      ..add(_fleet.machines.changes.listen(_onMachines));
    _look();
    return true;
  }

  /// The phone recognizes what the user says and reads the answers aloud.
  Talk _plain(Machine machine, ChatRef chat, TalkWords words) => Talk(
    speech: _speech,
    chat: machine.openChat(chat.agentId, chat.chatId),
    words: words,
    canSteer: () => machine.info.value.can(Ability.steer),
  )..start();

  /// A model hears and speaks by itself, if an account for that is there.
  LiveTalk _live(
    Machine machine,
    ChatRef chat,
    TalkWords words,
    String language,
  ) => LiveTalk(
    calls: _thisPhone.voiceCalls,
    line: _line,
    speech: _speech,
    chat: machine.openChat(chat.agentId, chat.chatId),
    words: words,
    agentId: chat.agentId,
    chatId: chat.chatId,
    open: (chatId) {
      _moves.add((
        from: chat,
        to: ChatRef(
          machineId: chat.machineId,
          agentId: chat.agentId,
          chatId: chatId,
        ),
      ));
      return machine.openChat(chat.agentId, chatId);
    },
    language: () => _voice.language.value ?? language,
    onUnavailable: (talk, trouble) => _fallBack(talk, words, trouble),
  )..start();

  void _fallBack(LiveTalk from, TalkWords words, Trouble? trouble) {
    final now = _now.value;
    if (now == null || now.talk != from) return;
    final chat = now.chat;
    from.close();
    _now.value = OngoingTalk(
      now.machine,
      _plain(now.machine, chat, words),
      asked: now.asked,
    );
    _look();
    if (trouble != null) _fallBacks.add(null);
  }

  void _onMachines(List<Machine> machines) {
    final id = _now.value?.machine.id;
    if (!machines.any((machine) => machine.id == id)) end();
  }

  /// The user has written [text] in [chat], where they may be talking.
  void wrote(ChatRef chat, String messageId, String text) {
    final now = _now.value;
    if (now != null && now.isIn(chat)) now.talk.wrote(messageId, text);
  }

  /// Nobody hears or speaks meanwhile.
  set isTakingPicture(bool value) => _look(isTakingPicture: value);

  /// Nobody hears or speaks while the user does something else, or while somebody
  /// stands in front of the locked app.
  void _look({bool? isHidden, bool? isTakingPicture}) {
    _isHidden = isHidden ?? _isHidden;
    _isTakingPicture = isTakingPicture ?? _isTakingPicture;
    final talk = _now.value?.talk;
    if (talk == null) return;
    // On the telephone nobody expects to have to look at it.
    final isUnseen = _isHidden && !talk.goesOnUnseen;
    final isBehindDoor = !_lock.isOpen && !_isHidden;
    if (isUnseen || isBehindDoor || _isTakingPicture) {
      talk.away();
    } else {
      talk.back();
    }
  }

  int _windows = 0;

  /// Something shows what goes on, until it says [disappears].
  void appears() => _windows += 1;

  /// Without a window nobody could end it. When the app is built anew, the new one
  /// is there before the old one goes.
  void disappears() {
    _windows -= 1;
    if (_windows == 0) end();
  }

  /// Ends what goes on. What the agent does goes on.
  void end() {
    _life?.dispose();
    _life = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _isHidden = false;
    final talk = _now.value?.talk;
    _now.value = null;
    talk?.close();
  }

  void close() {
    end();
    _now.close();
    unawaited(_fallBacks.close());
    unawaited(_moves.close());
  }
}
