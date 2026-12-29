import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/closed.dart';
import '../api/linking.dart';
import '../connection/wa_connection.dart';
import '../crypto/primitives.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'link_code.dart';
import 'link_draft.dart';

final Logger _log = Logger('fc.whatsapp.link');

/// The owner types a code in WhatsApp, which can be on this same phone.
final class CodeLinking implements LinkConfirmation {
  /// Throws a [WaClosed] for a number that cannot be one.
  CodeLinking(String number, this._draft, this._progress)
    : _account = _accountOf(number);

  /// How long somebody may take to find the place in WhatsApp and type the code.
  static const patience = Duration(minutes: 5);

  /// How long the phone of the owner may take to confirm once the code was typed.
  static const confirmPatience = Duration(minutes: 1);

  /// Each attempt to type the code costs this phone about a second of work.
  static const _maxAnswers = 10;

  final WaAddress _account;
  final LinkDraft _draft;
  final LinkProgress _progress;
  final String _code = newLinkCode();
  final CurveKeyPair _ephemeral = CurveKeyPair.generate();
  final Mutex _oneAtATime = Mutex();
  bool _isShown = false;
  int _answers = 0;

  static WaAddress _accountOf(String number) {
    final digits = number.replaceAll(RegExp('[^0-9]'), '');
    if (digits.length < 7 || digits.length > 15 || digits.startsWith('0')) {
      throw const WaClosed(WaEnd.linkExpired, code: 400);
    }
    return WaAddress(digits);
  }

  /// The owner leaves this app to type the code, so the connection can get lost
  /// meanwhile. The server knows the attempt by the keys of the draft.
  @override
  bool get canGoOn => _isShown;

  @override
  Future<void> offered(WaConnection connection, List<String> refs) =>
      _oneAtATime.run(() async {
        if (_isShown) return;
        final wrapped = await wrapWithCode(_code, _ephemeral.publicKey);
        await _ask(connection, 'companion_hello', [
          WaNode.bytes(
            'link_code_pairing_wrapped_companion_ephemeral_pub',
            wrapped,
          ),
          WaNode.bytes(
            'companion_server_auth_key_pub',
            _draft.link.noise.publicKey,
          ),
          const WaNode.text('companion_platform_id', '1'),
          // The server refuses any name it does not know.
          const WaNode.text('companion_platform_display', 'Chrome (Mac OS)'),
          WaNode.bytes('link_code_pairing_nonce', Uint8List(1)),
        ]);
        // Not before: a code that the server does not know can never work.
        _isShown = true;
        _progress
          ..expireAfter(patience)
          ..show(WaShowCode(_code));
      });

  /// Somebody typed a code on the phone of the account. Whether it was the right
  /// one, only that phone finds out.
  @override
  Future<void> notified(WaConnection connection, WaNode notification) =>
      _oneAtATime.run(() async {
        final hello = notification.child('link_code_companion_reg');
        if (hello == null || hello['stage'] != 'primary_hello') return;
        final ref = hello.child('link_code_pairing_ref')?.bytes;
        final identity = hello.child('primary_identity_pub')?.bytes;
        final wrapped = hello
            .child('link_code_pairing_wrapped_primary_ephemeral_pub')
            ?.bytes;
        if (!_isShown || ref == null || identity == null || wrapped == null) {
          return;
        }
        if (++_answers > _maxAnswers) {
          throw const WaClosed(WaEnd.linkExpired);
        }
        final LinkCodeFinish finish;
        try {
          finish = LinkCodeFinish.between(
            ephemeral: _ephemeral,
            identity: _draft.link.identity,
            primaryEphemeral: await unwrapWithCode(_code, wrapped),
            primaryIdentity: fromSignalKey(identity),
          );
        } on CryptoFailure catch (failure) {
          return _log.warning('The answer to the code is damaged', failure);
        }
        // Before the server hears of it: the confirmation is made with it.
        _draft.link = _draft.link.copyWith(advSecret: finish.advSecret);
        _progress
          ..expireAfter(confirmPatience)
          ..show(const WaLinking());
        await _ask(connection, 'companion_finish', [
          WaNode.bytes('link_code_pairing_wrapped_key_bundle', finish.bundle),
          WaNode.bytes(
            'companion_identity_public',
            _draft.link.identity.publicKey,
          ),
          WaNode.bytes('link_code_pairing_ref', ref),
        ]);
      });

  Future<void> _ask(
    WaConnection connection,
    String stage,
    List<WaNode> children,
  ) => connection.ask(
    WaNode(
      'iq',
      attributes: const {'to': waServer, 'type': 'set', 'xmlns': 'md'},
      children: [
        WaNode(
          'link_code_companion_reg',
          attributes: {
            'jid': _account.jid,
            'stage': stage,
            if (stage == 'companion_hello')
              'should_show_push_notification': 'true',
          },
          children: children,
        ),
      ],
    ),
  );

  @override
  void stop() {}
}
