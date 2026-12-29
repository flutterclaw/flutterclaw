/// Puts the runtime, the gateway and the channels together in one isolate.
///
/// The app starts a `NodeIsolate` and gives it the phone as `HostServices`.
/// Screens of the phone's own agents use typed calls, `node.run` and
/// `node.watch`; conversations go through `node.openSocket`, with the same
/// protocol a remote client speaks.
library;

export 'src/isolate/node_isolate.dart' show NodeIsolate;
export 'src/isolate/remote.dart' show Remote, RemoteGone, RemoteServer;
export 'src/local_node.dart' show LocalNode, NodeOptions, following;
export 'src/whatsapp_opener.dart'
    show
        WhatsAppFactory,
        WhatsAppPlace,
        linkedWhatsApp,
        whatsAppDatabase,
        whatsAppKeyName;
export 'src/whatsapp_version1.dart' show Version1WhatsApp;
