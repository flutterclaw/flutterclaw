/// WhatsApp for one account, as a linked device like WhatsApp Web.
///
/// Nothing here knows about agents or about the other messengers. What the rest
/// of the app uses is `WhatsAppClient` and the types around it. `LinkedWhatsApp` is
/// the real one.
library;

export 'src/api/client.dart';
export 'src/api/closed.dart';
export 'src/api/linking.dart';
export 'src/api/messages.dart';
export 'src/whatsapp_client.dart' show LinkedWhatsApp;
