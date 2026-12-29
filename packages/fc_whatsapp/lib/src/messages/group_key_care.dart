import '../people/wa_line.dart';
import '../wire/address.dart';

/// Looks after who has the key with which this device writes to a group.
///
/// Encrypting for many people takes several steps, and in between somebody can
/// leave. So whoever writes notes [versionOf] at the beginning, and nothing that
/// was made for another version counts.
///
/// It lives longer than a connection, because the answer to a message can come
/// late.
final class GroupKeyCare {
  final Map<WaAddress, int> _versions = {};

  int versionOf(WaAddress group) => _versions[group] ?? 0;

  /// Somebody left [group] and must not read on.
  void renew(WaLine line, WaAddress group) {
    _changed(group);
    line.groupKeys.renewKey(group, line.me);
  }

  /// [device] could not read a message of [group].
  void giveAgain(WaLine line, WaAddress group, WaAddress device) {
    _changed(group);
    line.groupKeys.giveAgain(group, device);
  }

  /// The server took a message of [version] that brought [devices] the key.
  void given(
    WaLine line,
    WaAddress group,
    Iterable<WaAddress> devices, {
    required int version,
  }) {
    // Otherwise they get it once more, which does no harm.
    if (version != versionOf(group)) return;
    line.groupKeys.markGiven(group, devices);
  }

  void _changed(WaAddress group) => _versions[group] = versionOf(group) + 1;
}
