/// `whatsapp.journey` on Android, with a WhatsApp on this computer. No test asks
/// the real one.
library;

import 'package:fc_daemon/fc_daemon.dart' show WhatsAppPlace;
import 'package:fc_whatsapp/fc_whatsapp.dart' show LinkedWhatsApp;
import 'package:fc_whatsapp/testing.dart' show FakeWhatsAppServer;

import '../boot/user.dart';
import 'app_walk.dart';

void main() {
  useRealTime();
  walkThroughTheApp(
    traits: {'android', 'phone'},
    journey: 'whatsapp',
    whatsApp: _linkedToAFake,
  );
}

/// Runs where the agents live, in an isolate of their own. The server ends with
/// it.
Future<LinkedWhatsApp> _linkedToAFake(WhatsAppPlace place) async {
  final server = await FakeWhatsAppServer.start(at: DateTime.now());
  return LinkedWhatsApp.open(
    place.database,
    key: place.key,
    clock: place.clock,
    stayAwake: place.stayAwake,
    server: server.address,
  );
}
