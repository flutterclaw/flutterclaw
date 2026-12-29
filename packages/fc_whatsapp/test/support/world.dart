import 'dart:async';

import 'package:fc_core/fc_core.dart' show CancelToken, CancelledException;
import 'package:fc_runtime/testing.dart' show FakeTime;
import 'package:fc_whatsapp/src/api/client.dart';
import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/api/linking.dart';
import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/whatsapp_client.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import 'quiet_conversation.dart';

/// A number that is reserved for films and books.
const String evasNumber = '12025550101';
const String benjaminsNumber = '12025550102';

/// WhatsApp with Eva and Benjamin, and time that only a test moves.
final class World {
  World._(this.server)
    : eva = server.addAccount(evasNumber, name: 'Eva'),
      benjamin = server.addAccount(benjaminsNumber, name: 'Benjamin');

  static Future<World> start() async {
    final world = World._(await FakeWhatsAppServer.start());
    addTearDown(() async {
      for (final phone in world._phones) {
        await phone.client.close();
      }
      await world.server.close();
    });
    return world;
  }

  final FakeWhatsAppServer server;
  final FakeTime time = FakeTime(DateTime.utc(2027, 1, 1, 9));
  final FakeWaAccount eva;
  final FakeWaAccount benjamin;
  final List<ThisPhone> _phones = [];

  /// A phone with this app, with what [db] has stored.
  ThisPhone phone({WhatsAppDb? db, bool talks = false}) {
    final phone = time.run(
      () => ThisPhone(this, db ?? WhatsAppDb.memory(), talks: talks),
    );
    _phones.add(phone);
    return phone;
  }

  /// A phone that is linked to [account], by QR code because that is quick.
  Future<ThisPhone> linkedPhone([
    FakeWaAccount? account,
    bool talks = false,
  ]) async {
    final phone = this.phone(talks: talks);
    await phone.linkTo(account ?? eva);
    return phone;
  }

  /// A phone that is linked to [account] and connected, and that sends and receives
  /// messages.
  Future<Running> talker([FakeWaAccount? account]) async =>
      (await linkedPhone(account, true)).online();

  /// Lets [duration] pass. A server on the same machine answers in between, also
  /// when the machine has a lot to do.
  Future<void> pass(Duration duration) =>
      time.elapse(duration, quiet: const Duration(milliseconds: 45));

  /// Lets one second after the other pass until [condition] holds.
  Future<void> passUntil(bool Function() condition, {int seconds = 15}) async {
    for (var i = 0; !condition(); i++) {
      if (i == seconds) fail('It did not happen in $seconds seconds');
      await pass(const Duration(seconds: 1));
    }
  }

  /// Lets short times pass until [condition] holds, for what waited at the server:
  /// between two parts of it a client waits a moment.
  Future<void> catchUp(bool Function() condition) async {
    for (var i = 0; !condition(); i++) {
      if (i == 1000) fail('It does not catch up');
      await time.elapse(const Duration(milliseconds: 100));
    }
  }

  /// Lets real time pass until [condition] holds. Timers do not fire meanwhile.
  Future<void> until(bool Function() condition, {String? reason}) async {
    for (var i = 0; !condition(); i++) {
      if (i == 3000) fail('It never happened: ${reason ?? 'the condition'}');
      await time.settle(const Duration(milliseconds: 3));
    }
  }
}

/// A phone on which this app runs.
final class ThisPhone {
  /// Only a phone that [talks] understands messages. The others take note of what
  /// comes, in [conversation].
  ThisPhone(this.world, this.db, {bool talks = false}) {
    client = LinkedWhatsApp(
      db,
      server: world.server.address,
      clock: world.time.clock,
      stayAwake: (atMost) async {
        leases++;
        return () => leases--;
      },
      conversation: talks ? null : (_, _) => conversation,
    );
  }

  final World world;
  final WhatsAppDb db;
  final QuietConversation conversation = QuietConversation();
  late final LinkedWhatsApp client;

  /// How many leases keep it awake now.
  int leases = 0;

  Linking link(WaLinkWay way) =>
      world.time.run(() => Linking(world, client.link(way)));

  /// Makes it a device of [account].
  Future<void> linkTo(FakeWaAccount account) async {
    final linking = link(const WaLinkByQr());
    final qr = await linking.next<WaShowQr>();
    await account.phone.scan(qr.text);
    await linking.end;
  }

  Running run() => _start(client.run);
  Running fetch() => _start(client.fetch);

  /// Runs until the server has accepted this phone and nothing waits any more.
  Future<Running> online() async {
    final running = run();
    await world.until(() => running.isCaughtUp, reason: 'online');
    return running;
  }

  Running _start(Future<void> Function(WaListener, CancelToken) body) =>
      world.time.run(() => Running(this, body));
}

/// Somebody who links, and what they see.
final class Linking {
  Linking(this._world, Stream<WaLinkStep> steps) {
    _listening = steps.listen(
      this.steps.add,
      onError: (Object error) => failure = error,
      onDone: _done.complete,
    );
  }

  final World _world;
  late final StreamSubscription<WaLinkStep> _listening;
  final Completer<void> _done = Completer();
  final List<WaLinkStep> steps = [];
  Object? failure;
  int _seen = 0;

  bool get isOver => _done.isCompleted;

  /// The next step of this kind that this did not give before.
  Future<T> next<T extends WaLinkStep>() async {
    T? found;
    await _world.until(() {
      while (found == null && _seen < steps.length) {
        if (steps[_seen++] case final T step) found = step;
      }
      return found != null || isOver;
    }, reason: '$T');
    return found ?? fail('Linking ended with $failure, without a $T');
  }

  /// Waits for the last step. Throws why it failed.
  Future<WaAccount> get end async {
    await over;
    if (failure case final WaClosed closed) throw closed;
    return (steps.last as WaLinked).account;
  }

  Future<void> get over => _world.until(() => isOver, reason: 'the end');

  /// Whoever links goes away.
  Future<void> leave() => _listening.cancel();
}

/// A call of `run` or `fetch`.
final class Running implements WaListener {
  Running(
    this.phone,
    Future<void> Function(WaListener listener, CancelToken cancel) body,
  ) {
    body(this, cancel)
        .onError<Object>((error, _) => failure = error)
        .whenComplete(() => isOver = true)
        .ignore();
  }

  final ThisPhone phone;
  final CancelToken cancel = CancelToken();
  final List<WaAccount> ready = [];
  bool isOver = false;
  Object? failure;

  /// Everything that was handed over.
  final List<WaMessage> messages = [];

  /// Set it to keep whoever hands over a message waiting.
  Completer<void>? gate;

  /// Set it to refuse what is handed over.
  bool isBroken = false;

  LinkedWhatsApp get client => phone.client;

  Iterable<String> get texts => messages.map((message) => message.text);

  /// Waits until [count] messages were handed over in all.
  Future<void> has(int count) => phone.world.until(
    () => messages.length >= count,
    reason: '$count messages, and not ${messages.length}',
  );

  /// Sends a text.
  Future<WaSent> say(WaAddress chat, String text, {String? id}) =>
      send(chat, WaOutgoing(id: id ?? newWaMessageId(), text: text));

  Future<WaSent> send(WaAddress chat, WaOutgoing message) => phone.world.time
      .run(() => client.send(chat.chatId, message, cancel: CancelToken.never));

  bool get isCaughtUp {
    if (isOver) fail('It ended with $failure');
    final device = phone.world.server.deviceOf(phone.db.link.read()?.me);
    return ready.isNotEmpty && (device?.isActive ?? false);
  }

  /// Why it ended.
  Future<WaClosed> get why async {
    await phone.world.until(() => isOver, reason: 'the end');
    return failure! as WaClosed;
  }

  /// Ends it from here.
  Future<void> stop() async {
    cancel.cancel('the test is over');
    await phone.world.until(() => isOver, reason: 'the end');
    expect(failure, isA<CancelledException>());
  }

  @override
  void onReady(WaAccount account) => ready.add(account);

  @override
  Future<void> onMessage(WaMessage message) async {
    messages.add(message);
    await gate?.future;
    if (isBroken) throw StateError('broken');
  }
}
