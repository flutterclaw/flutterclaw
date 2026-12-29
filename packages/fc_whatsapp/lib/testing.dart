/// WhatsApp without WhatsApp, for tests.
///
/// `FakeWhatsApp` is a client whose server is the test, for what is built on
/// `WhatsAppClient`. `FakeWhatsAppServer` is a server that speaks the real protocol,
/// for the client itself.
library;

export 'src/testing/fake_account.dart';
export 'src/testing/fake_client.dart';
export 'src/testing/fake_connection.dart';
export 'src/testing/fake_files.dart';
export 'src/testing/fake_linking.dart' show FakeLinkProblem;
export 'src/testing/fake_people.dart' show FakeGroup, fakeHashOf;
export 'src/testing/fake_phone.dart';
export 'src/testing/fake_whatsapp.dart';
