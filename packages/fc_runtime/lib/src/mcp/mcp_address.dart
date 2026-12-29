import '../api/mcp_server.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../services/config/local_config.dart' show forgetPreviousConfig;
import '../tools/net/shown_address.dart';
import 'mcp_change.dart';
import 'mcp_settings.dart';

/// The addresses of servers. One with a key in it is in the keychain, and the
/// configuration has stars where the key is.
final class McpAddresses {
  McpAddresses(this._kernel, this._settings);

  final Kernel _kernel;
  final McpSettings _settings;

  /// Where requests to [server] go. If its address was changed behind our back,
  /// that is the new one, and the key goes nowhere.
  Future<Uri> of(McpServer server) async {
    final shown = server.url!;
    if (!hasStars(shown)) return shown;
    final whole = await _wholeAddressOf(server.name, shown);
    return whole == null ? shown : Uri.parse(whole);
  }

  /// Stars in [url] are what somebody was shown, and mean what they meant there.
  /// They stay stars wherever they were put, or the key would come to light in a
  /// place that no rule knows.
  Future<Uri> change(
    McpChange change,
    String name,
    Uri url,
    McpServer? before,
  ) async {
    final old = before?.url;
    if (url != old && _removed.hasMatch('$url')) {
      throw invalid(
        'url',
        'The key in this address was removed when it was shown. Enter the '
            'whole address.',
      );
    }
    final key = McpSettings.addressSecretOf(name);
    final shown = shownAddress(url);
    final known = old == null || !hasStars(old)
        ? null
        : await _wholeAddressOf(name, old);
    // Nothing is known about it that could change.
    if (url == old && url == shown && known == null) return shown;
    final whole = known == null || !hasStars(url)
        ? url
        : withoutStars(url, shown: old!, whole: known);
    if (whole == shown) {
      change.delete(key);
      return shown;
    }
    final next = (about: '$shown', value: '$whole');
    change.replace(
      key,
      next: next,
      before: known == null ? null : (about: '$old', value: known),
      settled: _aboutAddress('$whole') == '$shown' ? '$whole' : heldLine(next),
    );
    return shown;
  }

  Future<String?> _wholeAddressOf(String name, Uri shown) async => wholeIn(
    await _kernel.host.secrets.read(McpSettings.addressSecretOf(name)),
    shown,
  );

  /// All of the address that is [shown], if the [entry] of the keychain has it.
  static String? wholeIn(String? entry, Uri shown) =>
      heldFor(entry, '$shown', aboutOf: _aboutAddress) ??
      // Shown when fewer keys were recognized.
      heldFor(entry, '${shownAddress(shown)}', aboutOf: _aboutAddress);

  static String _aboutAddress(String whole) =>
      '${shownAddress(Uri.parse(whole))}';

  /// What `redactSecrets` leaves, also as a part of an address.
  static final RegExp _removed = RegExp(
    r'\[redacted\]|%5Bredacted%5D',
    caseSensitive: false,
  );

  /// Moves keys that are readable in the configuration to the keychain. They are
  /// from a version that did not recognize them. Returns whether all went well.
  Future<bool> hideKeys() async {
    var isDone = true;
    for (final server in _settings.servers) {
      final url = server.url;
      if (url == null || shownAddress(url) == url) continue;
      try {
        await _hideKeyOf(server.name, url);
      } on Object {
        // The next start tries again. Until then it works as it did.
        isDone = false;
      }
    }
    return isDone;
  }

  Future<void> _hideKeyOf(String name, Uri url) async {
    final secrets = McpChange(_kernel);
    final shown = await change(secrets, name, url, _settings.find(name));
    await secrets.around(() async {
      if (_settings.find(name)?.url != url) {
        throw StateError('Somebody has just changed the address.');
      }
      await _kernel.config.patch({
        'mcp_servers': {
          name: {'url': '$shown'},
        },
      });
    });
    forgetPreviousConfig(_kernel.home);
  }
}
