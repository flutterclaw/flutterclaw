import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'client_store.dart';

/// Somebody who wants to sign in, as shown to the owner of the phone.
@immutable
final class SignInRequest {
  const SignInRequest({
    required this.id,
    required this.address,
    required this.browser,
    required this.choices,
    required this.createdAt,
    required this.expiresAt,
  });

  final String id;

  /// Where the request came from.
  final String address;

  /// A guess such as "Chrome on macOS". May be empty.
  final String browser;

  /// Three numbers. The one that is also on the screen of the other machine is
  /// the right one. Having to choose it keeps people from approving a request
  /// they did not make.
  final List<String> choices;
  final DateTime createdAt;
  final DateTime expiresAt;
}

/// The request cannot be accepted. [message] is safe to show.
final class SignInRefused implements Exception {
  const SignInRefused(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => 'SignInRefused($status, $message)';
}

/// What the waiting browser page has to do.
@immutable
sealed class SignInStep {
  const SignInStep();
}

/// Show [code] and ask again.
final class SignInWaiting extends SignInStep {
  const SignInWaiting(this.code);

  final String code;
}

/// Go to [location], an address of the program that asked.
final class SignInFinished extends SignInStep {
  const SignInFinished(this.location, {required this.isApproved});

  final Uri location;
  final bool isApproved;
}

/// The request is unknown or too old.
final class SignInGone extends SignInStep {
  const SignInGone();
}

/// Sign-in for native programs, approved on the phone.
///
/// This is the authorization code flow with PKCE (RFC 7636, RFC 8252) that
/// Hermes gateways offer. The program opens a page of the phone in a browser,
/// the page shows a number, the owner picks that number on the phone, and the
/// browser returns to the program with a code it exchanges for tokens.
final class SignInBroker {
  SignInBroker(
    this._clients, {
    this._clock = const SystemClock(),
    Random? random,
  }) : _random = random ?? Random.secure();

  static const Duration requestLifetime = Duration(minutes: 5);
  static const Duration codeLifetime = Duration(minutes: 2);

  /// Every request rings the phone, so few are allowed in [requestLifetime].
  /// Those the owner refused count as well: otherwise the next one would ring as
  /// soon as they did.
  static const int _maxPerAddress = 3;

  /// From all other machines together.
  static const int _maxRequests = 8;
  static const int _maxCodes = 32;

  final ClientStore _clients;
  final Clock _clock;
  final Random _random;
  final Map<String, _Pending> _pending = {};
  final Map<String, _IssuedCode> _codes = {};
  final StreamController<void> _changes = StreamController.broadcast();
  Timer? _expiry;

  /// Requests that wait for the owner, oldest first.
  List<SignInRequest> get waiting => [
    for (final entry in _pending.values)
      if (entry.outcome == null) entry.request,
  ];

  /// Emits when [waiting] changes.
  Stream<void> get changes => _changes.stream;

  /// Starts a request and returns the secret handle of its page. The network
  /// cannot use up the requests of programs on this phone, which are [isLocal].
  String begin({
    required String challenge,
    required Uri redirectUri,
    required String state,
    required String address,
    required String browser,
    bool isLocal = false,
  }) {
    _dropExpired();
    final counted = [
      for (final entry in _pending.values)
        if (entry.outcome is! _Approved && entry.isLocal == isLocal) entry,
    ];
    final fromThere = counted.where(
      (entry) => isLocal || entry.request.address == address,
    );
    if (fromThere.length >= _maxPerAddress || counted.length >= _maxRequests) {
      throw const SignInRefused(
        503,
        'Too many sign-in requests are waiting. Answer them on the phone, or '
        'try again in a few minutes.',
      );
    }
    final now = _clock.now();
    final choices = _threeNumbers();
    final page = randomToken();
    _pending[page] = _Pending(
      request: SignInRequest(
        id: randomHex(8),
        address: address,
        browser: browser,
        choices: List.unmodifiable(choices),
        createdAt: now,
        expiresAt: now.add(requestLifetime),
      ),
      code: choices[_random.nextInt(choices.length)],
      challenge: challenge,
      redirectUri: redirectUri,
      state: state,
      isLocal: isLocal,
      startedAt: _clock.elapsed(),
    );
    _scheduleExpiry();
    _changes.add(null);
    return page;
  }

  /// The owner chose a number. A wrong one refuses the request, so nobody can
  /// try them all.
  ///
  /// Returns whether the client was let in.
  bool approve(
    String requestId, {
    required String choice,
    bool canApprove = true,
    bool canAdminister = false,
  }) {
    final entry = _find(requestId);
    if (entry == null) return false;
    if (choice != entry.code) {
      _settle(entry, const _Denied());
      return false;
    }
    while (_codes.length >= _maxCodes) {
      _codes.remove(_codes.keys.first);
    }
    final code = randomToken();
    _codes[code] = _IssuedCode(
      challenge: entry.challenge,
      address: entry.request.address,
      browser: entry.request.browser,
      canApprove: canApprove,
      canAdminister: canAdminister,
      issuedAt: _clock.elapsed(),
    );
    _settle(entry, _Approved(code));
    return true;
  }

  void deny(String requestId) {
    final entry = _find(requestId);
    if (entry != null) _settle(entry, const _Denied());
  }

  /// What the page has to do now.
  SignInStep stepOf(String page) {
    _dropExpired();
    final entry = _pending[page];
    if (entry == null) return const SignInGone();
    final outcome = entry.outcome;
    if (outcome == null) return SignInWaiting(entry.code);
    return SignInFinished(
      _withQuery(entry.redirectUri, {
        ...switch (outcome) {
          _Approved(:final code) => {'code': code},
          _Denied() => {'error': 'access_denied'},
        },
        'state': entry.state,
      }),
      isApproved: outcome is _Approved,
    );
  }

  /// Like [stepOf], but waits up to [patience] for the owner's decision.
  Future<SignInStep> next(
    String page, {
    Duration patience = const Duration(seconds: 25),
  }) async {
    final entry = _pending[page];
    if (entry != null && entry.outcome == null) {
      await entry.settled.future.timeout(patience, onTimeout: () {});
    }
    return stepOf(page);
  }

  /// Exchanges a code for tokens. The code stops working whatever the answer;
  /// null when it was not valid or [verifier] does not match.
  IssuedLogin? redeem({required String code, required String verifier}) {
    final issued = _codes.remove(code);
    if (issued == null ||
        _clock.elapsed() - issued.issuedAt > codeLifetime ||
        !constantTimeEquals(issued.challenge, challengeOf(verifier))) {
      return null;
    }
    return _clients.createLogin(
      label: issued.browser.isEmpty ? issued.address : issued.browser,
      canApprove: issued.canApprove,
      canAdminister: issued.canAdminister,
      address: issued.address,
    );
  }

  /// RFC 7636, section 4.2.
  static String challengeOf(String verifier) =>
      base64UrlNoPad(sha256.convert(utf8.encode(verifier)).bytes);

  void close() {
    _expiry?.cancel();
    for (final entry in _pending.values) {
      if (!entry.settled.isCompleted) entry.settled.complete();
    }
    _pending.clear();
    _codes.clear();
    unawaited(_changes.close());
  }

  _Pending? _find(String requestId) {
    _dropExpired();
    for (final entry in _pending.values) {
      if (entry.request.id == requestId && entry.outcome == null) return entry;
    }
    return null;
  }

  void _settle(_Pending entry, _Outcome outcome) {
    entry.outcome = outcome;
    entry.settled.complete();
    _changes.add(null);
  }

  void _dropExpired() {
    final now = _clock.elapsed();
    _codes.removeWhere((_, entry) => now - entry.issuedAt > codeLifetime);
    var changed = false;
    _pending.removeWhere((_, entry) {
      if (now - entry.startedAt <= requestLifetime) return false;
      if (!entry.settled.isCompleted) {
        entry.settled.complete();
        changed = true;
      }
      return true;
    });
    if (changed) _changes.add(null);
  }

  /// Takes a request off the owner's screen when it expires. No timer runs
  /// while nobody wants to sign in.
  void _scheduleExpiry() {
    _expiry?.cancel();
    _expiry = Timer(requestLifetime + const Duration(seconds: 1), () {
      _dropExpired();
      _pending.isEmpty ? _expiry = null : _scheduleExpiry();
    });
  }

  /// Different numbers of two digits.
  List<String> _threeNumbers() {
    final numbers = <String>{};
    while (numbers.length < 3) {
      numbers.add('${10 + _random.nextInt(90)}');
    }
    return numbers.toList();
  }

  static Uri _withQuery(Uri uri, Map<String, String> more) =>
      uri.replace(queryParameters: {...uri.queryParametersAll, ...more});
}

final class _Pending {
  _Pending({
    required this.request,
    required this.code,
    required this.challenge,
    required this.redirectUri,
    required this.state,
    required this.isLocal,
    required this.startedAt,
  });

  final SignInRequest request;

  /// The number the page shows.
  final String code;
  final String challenge;
  final Uri redirectUri;
  final String state;
  final bool isLocal;
  final Duration startedAt;
  final Completer<void> settled = Completer();
  _Outcome? outcome;
}

sealed class _Outcome {
  const _Outcome();
}

final class _Approved extends _Outcome {
  const _Approved(this.code);

  final String code;
}

final class _Denied extends _Outcome {
  const _Denied();
}

final class _IssuedCode {
  const _IssuedCode({
    required this.challenge,
    required this.address,
    required this.browser,
    required this.canApprove,
    required this.canAdminister,
    required this.issuedAt,
  });

  final String challenge;
  final String address;
  final String browser;
  final bool canApprove;
  final bool canAdminister;
  final Duration issuedAt;
}
