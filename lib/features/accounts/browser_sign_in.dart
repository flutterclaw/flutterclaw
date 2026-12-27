import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/parts/attempt.dart';
import '../../local/this_phone.dart';

/// Where a sign-in with a browser stands.
sealed class SignInProgress {
  const SignInProgress();
}

final class SignInIdle extends SignInProgress {
  const SignInIdle();
}

/// The browser is about to open.
final class SignInStarting extends SignInProgress {
  const SignInStarting();
}

/// The user is in the browser, and types [code] there if there is one.
final class SignInWaiting extends SignInProgress {
  const SignInWaiting({required this.id, required this.page, this.code});

  /// For `Accounts.endedAt`.
  final String id;
  final Uri page;
  final String? code;
}

final class SignInSucceeded extends SignInProgress {
  const SignInSucceeded(this.providerId);

  final String providerId;
}

final class SignInDidNotWork extends SignInProgress {
  const SignInDidNotWork(this.trouble);

  final Trouble trouble;
}

/// One attempt at a time to sign in with a browser.
final class BrowserSignIn extends ValueNotifier<SignInProgress> {
  BrowserSignIn() : super(const SignInIdle());

  StreamSubscription<AccountSignIn>? _attempt;

  bool get isUnderWay => value is SignInStarting || value is SignInWaiting;

  /// Follows [steps] until the account is connected. Does nothing while an
  /// attempt is under way.
  void start(Stream<AccountSignIn> steps) {
    if (isUnderWay) return;
    value = const SignInStarting();
    _attempt = steps.listen(
      (step) => value = switch (step) {
        AccountInBrowser(:final id, :final page, :final code) => SignInWaiting(
          id: id,
          page: page,
          code: code,
        ),
        AccountConnected(:final account) => SignInSucceeded(account.id),
      },
      onError: (Object error, StackTrace trace) =>
          value = SignInDidNotWork(troubleOf(error, trace)),
      onDone: () {
        if (isUnderWay) value = const SignInIdle();
      },
      cancelOnError: true,
    );
  }

  /// Gives up.
  void cancel() {
    unawaited(_attempt?.cancel());
    _attempt = null;
    value = const SignInIdle();
  }

  @override
  void dispose() {
    unawaited(_attempt?.cancel());
    super.dispose();
  }
}
