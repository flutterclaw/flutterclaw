import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'mcp_grant.dart';

/// A code that the user types in on a page of a service, so that this phone gets
/// access (RFC 8628).
@immutable
final class McpCode {
  const McpCode({
    required this.device,
    required this.shown,
    required this.page,
    required this.interval,
    required this.lifetime,
  });

  /// Null for an answer that cannot be used.
  static McpCode? read(JsonMap json) {
    final device = json.text('device_code');
    final shown = json.text('user_code');
    final page = Uri.tryParse(json.text('verification_uri') ?? '');
    if (device == null || shown == null || !_isCode.hasMatch(shown)) {
      return null;
    }
    if (page == null || !page.isScheme('https') || page.host.isEmpty) {
      return null;
    }
    return McpCode(
      device: device,
      shown: shown,
      page: page,
      interval: Duration(seconds: (json.integer('interval') ?? 5).clamp(1, 60)),
      lifetime: Duration(
        seconds: (json.integer('expires_in') ?? longest.inSeconds).clamp(
          1,
          longest.inSeconds,
        ),
      ),
    );
  }

  /// How long a sign-in with a code may take, whatever the service says.
  static const Duration longest = Duration(minutes: 15);

  /// It stands large on the screen, so it must not be a text of its own.
  static final RegExp _isCode = RegExp(r'^[A-Za-z0-9-]{4,20}$');

  /// The secret half, with which this phone asks for the access.
  final String device;

  /// What the user types in.
  final String shown;
  final Uri page;

  /// How long to wait between two questions.
  final Duration interval;
  final Duration lifetime;
}

/// What a service says when it is asked about a [McpCode].
sealed class McpCodeAnswer {
  const McpCodeAnswer();
}

/// The user has not typed it in yet.
final class McpCodeWaits extends McpCodeAnswer {
  const McpCodeWaits({this.isTooOften = false});

  /// It wants to be asked less often.
  final bool isTooOften;
}

final class McpCodeTaken extends McpCodeAnswer {
  const McpCodeTaken(this.grant);

  final McpGrant grant;
}
