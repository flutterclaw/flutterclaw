/// The app as a user has it: the real pages, the real agents in their isolate,
/// the real gateway, and a client of another program. Only the phone around it
/// and the model are played.
library;

import 'dart:async';
import 'dart:io';

import 'package:fc_design/fc_design.dart';
// ignore: depend_on_referenced_packages, the app itself has no use for it.
import 'package:fc_hermes/fc_hermes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/app_navigator.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'model_server.dart';
import 'support.dart';
import 'user.dart';

void main() {
  useRealTime();

  testWidgets('from the first start to a client on another machine', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final model = await ModelServer.start();
    addTearDown(model.close);
    final phone = AppPhone();
    await phone.open();
    await tester.show(phone);

    // An account.
    await tester.touch(find.text(englishWords.welcomeStart));
    await tester.touch(find.text(englishWords.accountsAllProviders));
    await tester.write('zzz');
    await tester.touch(find.text(englishWords.accountsOwnServer));
    await tester.write(model.address);
    await tester.write('Home', at: 1);
    await tester.write(ModelServer.key, at: 2);
    await tester.touch(
      find.widgetWithText(FcButton, englishWords.accountsConnect),
    );
    await tester.see(find.text(englishWords.accountsIsConnected('Home')));
    await tester.touch(find.text(englishWords.accountsContinue));

    // A name, and nothing else that has to be answered.
    await tester.see(find.text(englishWords.welcomeNameTitle));
    await tester.write('Molty');
    await tester.touch(find.text(englishWords.welcomeNext));
    await tester.see(find.text(englishWords.welcomeAnyTime('Molty')));
    // The first chat, with an answer that arrives in two halves.
    model.turns['you speak first'] = (reply) =>
        reply.say('Hello, I am Molty. What may I call you?');
    await tester.touch(find.text(englishWords.welcomeStartChatting));
    // The agent has the first word.
    await tester.see(findText('What may I call you?'));
    expect(model.asked, hasLength(1));
    // It goes by its new name at once, and has the plain orb.
    await tester.see(findText('Ask Molty anything'));
    final agents = await until(
      phone.core.fleet.machines.value.single.agents.all,
      (agents) => agents.single.name == 'Molty',
    );
    expect(agents.single.emoji, isNull);
    final half = Completer<void>();
    model.turns['capital of France'] = (reply) async {
      await reply.say('It is **Par');
      await half.future;
      await reply.say('is**, on the Seine.');
    };
    await tester.say('What is the capital of France?');
    await tester.see(findText('It is Par'));
    expect(findText('Seine'), findsNothing);
    half.complete();
    await tester.see(findText('It is Paris, on the Seine.'));

    // A tool that asks.
    model.turns['Show me'] = (reply) => reply.call('open', {
      'action': 'url',
      'target': 'https://trains.example/tickets',
    });
    model.turns['opened'] = (reply) => reply.say('There are the tickets.');
    await tester.say('Show me the train');
    await tester.see(find.byType(FcApprovalCard));
    expect(findText('trains.example/tickets'), findsWidgets);
    expect(phone.phone.doors.opened, isEmpty);
    await tester.touch(find.text(englishWords.chatAllowOnce));
    await tester.see(findText('There are the tickets.'));
    // The line that stays says whose answer it was.
    expect(find.textContaining(englishWords.askAllowed), findsOneWidget);
    expect(find.textContaining(englishWords.askAllowedElsewhere), findsNothing);
    expect(phone.phone.doors.opened, [
      Uri.parse('https://trains.example/tickets'),
    ]);
    expect(model.refused, 0);

    // A model for this agent alone, from the menu of the phone.
    final agent = phone.core.phone.agents.all.value.single;
    phone.app!.navigator.go(Destination.agents, [
      AgentModelSpot(phone.core.fleet.machines.value.single.id, agent.id),
    ]);
    await tester.touch(find.text(englishWords.agentsModelOwn));
    await tester.see(find.text(englishWords.pickModel));
    // The page behind the sheet names it too, as the default.
    await tester.touch(find.text(ModelServer.model).last);
    await until(
      phone.core.phone.agents.all,
      (agents) => '${agents.single.model}' == 'home/${ModelServer.model}',
    );
    phone.app!.navigator.go(Destination.chats);

    // The process is killed, and the app opened again.
    await tester.leave();
    await phone.kill();
    await phone.open();
    await tester.show(phone);
    await tester.touch(findText('There are the tickets.'));
    await tester.see(findText('It is Paris, on the Seine.'));
    await tester.say('And now?');
    await tester.see(findText('ok'));

    // Somebody at a computer signs in, and is let in on the phone.
    final connections = phone.core.phone.connections;
    await connections.setReach(GatewayReach.loopback);
    final port = (await until(
      connections.status,
      (status) => status.ports.any(
        (port) => port.use == GatewayPort.hermes && port.isListening,
      ),
    )).ports.firstWhere((port) => port.use == GatewayPort.hermes).port;
    final remote = HermesRemote(
      address: GatewayAddress.parse('http://127.0.0.1:$port'),
      credentials: MemoryCredentialStore(),
      identity: const HermesClientIdentity(version: '1'),
    );
    addTearDown(remote.close);
    final browser = _Browser();
    final signingIn = remote.signIn(openBrowser: browser.open);
    final number = await browser.number.future;
    phone.app!.navigator.show(Place.inbox);
    await tester.touch(find.text(number));
    await signingIn;
    remote.connection.start();
    await remote.connection.whenConnected();
    // The chat is open on the phone, so the server has it in its memory.
    final row = (await remote.gateway.sessions.listLive()).single;
    final said = [
      for (final message in (await remote.gateway.sessions.transcript(
        row.id,
      )).messages)
        if (message.text.isNotEmpty) '${message.role}: ${message.text}',
    ];
    // A client of another program sees that the agent spoke first, and nothing of
    // how it came to that.
    expect(said.first, 'assistant: Hello, I am Molty. What may I call you?');
    expect(said[1], 'user: What is the capital of France?');
    expect(said, contains('assistant: It is **Paris**, on the Seine.'));
    expect(said.last, 'assistant: ok');

    await tester.leave();
    semantics.dispose();
    await phone.endProcess();
  }, timeout: const Timeout(Duration(minutes: 2)));
}

/// A browser on the computer of the user.
final class _Browser {
  final number = Completer<String>();
  final _client = HttpClient();

  Future<void> open(Uri page) async {
    final (html, address) = await _get(page);
    number.complete(
      RegExp(r'class="code"[^>]*>(\d\d)<').firstMatch(html)!.group(1),
    );
    unawaited(_follow(address));
  }

  /// Waits like the page does, and goes where it is sent.
  Future<void> _follow(Uri page) async {
    final (answer, _) = await _get(page.replace(path: '/auth/native/wait'));
    final next = RegExp('"location": ?"([^"]+)"').firstMatch(answer)!.group(1)!;
    await _get(Uri.parse(next.replaceAll(r'\/', '/')));
    _client.close();
  }

  Future<(String, Uri)> _get(Uri address) async {
    final response = await (await _client.getUrl(address)).close();
    final text = await response
        .transform(const SystemEncoding().decoder)
        .join();
    final hops = response.redirects;
    return (
      text,
      hops.isEmpty ? address : address.resolveUri(hops.last.location),
    );
  }
}
