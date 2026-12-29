import '../api/closed.dart';
import '../api/linking.dart';
import '../connection/queries.dart';
import '../connection/wa_connection.dart';
import '../store/link_store.dart';
import '../store/prekey_store.dart';
import '../wire/node.dart';

/// A link that nobody has confirmed yet. It stays in the memory, so that giving up
/// leaves nothing behind, and a link that still works is only replaced by one that
/// works too.
final class LinkDraft {
  LinkDraft(DateTime now) : this._(DeviceLink.generate(), now);

  LinkDraft._(this.link, DateTime now)
    : signedPreKey = SignedPreKey.create(1, link.identity, now);

  DeviceLink link;
  final SignedPreKey signedPreKey;
}

/// How the owner can confirm a [LinkDraft]: one of the two ways to link.
abstract interface class LinkConfirmation {
  /// The server is ready to link, and gave [refs] by which it knows this attempt.
  /// With a connection after the first one this comes again.
  Future<void> offered(WaConnection connection, List<String> refs);

  /// The server told something about the attempt.
  Future<void> notified(WaConnection connection, WaNode notification);

  /// Whether another connection can go on with the same attempt after this one got
  /// lost.
  bool get canGoOn;

  /// Ends all timers.
  void stop();
}

/// What a [LinkConfirmation] tells whoever runs it.
abstract interface class LinkProgress {
  void show(WaLinkStep step);

  /// The attempt ends after [duration], unless this is called again before.
  void expireAfter(Duration duration);
}

/// What a refusal of the server means for an attempt.
WaClosed refusedLink(WaRefused refused) => WaClosed(
  refused.code == 429 ? WaEnd.slowDown : WaEnd.linkExpired,
  code: refused.code,
);
