import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:fc_core/fc_core.dart' show Clock;

import '../api/linking.dart';
import '../connection/wa_connection.dart';
import '../crypto/primitives.dart';
import '../wire/node.dart';
import 'link_draft.dart';

/// The owner scans a picture with the phone where they use WhatsApp.
final class QrLinking implements LinkConfirmation {
  QrLinking(this._draft, this._progress, this._clock);

  /// The first picture stays longer, because people have to find the place in
  /// WhatsApp first.
  static const first = Duration(seconds: 60);
  static const next = Duration(seconds: 20);

  final LinkDraft _draft;
  final LinkProgress _progress;
  final Clock _clock;
  final Queue<String> _refs = Queue();
  Timer? _timer;
  String? _ref;
  DateTime? _until;

  @override
  bool get canGoOn => false;

  @override
  Future<void> offered(WaConnection connection, List<String> refs) async {
    _refs
      ..clear()
      ..addAll(refs);
    _showNext(first);
  }

  void _showNext(Duration duration) {
    if (_refs.isEmpty) return _progress.expireAfter(Duration.zero);
    _ref = _refs.removeFirst();
    _until = _clock.now().add(duration);
    _timer?.cancel();
    _timer = Timer(duration, () => _showNext(next));
    _show();
  }

  /// The server gave up the secret that is in the picture. The rest of it still
  /// holds, so the same picture comes with another secret.
  @override
  Future<void> notified(WaConnection connection, WaNode notification) async {
    final isRefresh =
        notification['type'] == 'companion_reg_refresh' &&
        (notification.child('companion_reg_refresh') != null ||
            notification.child('pair-device-rotate-qr') != null);
    if (!isRefresh) return;
    _draft.link = _draft.link.copyWith(advSecret: randomBytes(32));
    _show();
  }

  void _show() {
    final ref = _ref;
    if (ref == null) return;
    final link = _draft.link;
    final parts = [
      ref,
      base64.encode(link.noise.publicKey),
      base64.encode(link.identity.publicKey),
      base64.encode(link.advSecret),
      // Chrome.
      '1',
    ].join(',');
    _progress.show(
      WaShowQr('https://wa.me/settings/linked_devices#$parts', _until!),
    );
  }

  @override
  void stop() => _timer?.cancel();
}
