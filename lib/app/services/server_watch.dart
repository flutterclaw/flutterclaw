import 'package:fc_client/fc_client.dart' show Live;

export 'package:fc_client/fc_client.dart' show Live;

/// What this phone knows about itself as a server, beyond what its agents can
/// tell: they do not notice that they were asleep.
abstract interface class ServerWatch {
  /// Whether the agents go on also when the app is not on the screen: with the
  /// service of Android, or with the silent sound of an iPhone.
  Live<bool> get isServed;

  /// Has them go on again, after the owner pressed *Stop* in the notification or
  /// the system ended it. [isServed] tells what came of it.
  void start();

  /// What the page that stays on follows while it is shown.
  Live<PhoneCondition> get condition;

  /// When the phone last woke up to look after its connections. Null when it has
  /// not since the app was started, and on iOS.
  DateTime? get lastPulseAt;

  /// When the messenger [channelId] was not connected in the last day, although
  /// it had been before. The oldest first. Forgotten when the app is ended.
  List<LinkGap> gapsOf(String channelId);

  /// Whether a gateway answers at [address], asked the way another device would.
  Future<bool> answersAt(Uri address);
}

/// A time without connection. Without [to] it still goes on.
typedef LinkGap = ({DateTime from, DateTime? to});

/// How the phone is, as far as that matters to a server that somebody left alone.
typedef PhoneCondition = ({
  bool isOnline,

  /// True on a charger, also when full, and where the system cannot tell.
  bool isCharging,

  /// Between 0 and 100. Null when unknown.
  int? battery,

  /// Hot enough that the system slows the phone down.
  bool isHot,
});
