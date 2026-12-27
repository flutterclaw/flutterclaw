import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show ProviderView;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import 'chat_acts.dart';
import 'lines/remedy.dart';

/// Failures after which the user has changed something, so that the agent may be
/// able to answer now. Known until the app ends, whichever chats are closed.
final _repairedProvider = Provider<ValueNotifier<Set<(String, String)>>>((ref) {
  final repaired = ValueNotifier(const <(String, String)>{});
  ref.onDispose(repaired.dispose);
  return repaired;
});

/// Brings the agent of one open chat back to work after a [ChatFailure].
final class Repairs {
  Repairs(this._acts, this._page, this._ref) {
    _acts.isLookedAt.addListener(_onLook);
  }

  final ChatActs _acts;
  final BuildContext _page;
  final WidgetRef _ref;

  late final ValueNotifier<Set<(String, String)>> _made = _ref.read(
    _repairedProvider,
  );

  /// Tells when something was repaired.
  Listenable get made => _made;

  /// The user went elsewhere to repair these and is not back yet.
  final Set<String> _begun = {};
  bool _isClosed = false;

  void close() {
    _isClosed = true;
    _acts.isLookedAt.removeListener(_onLook);
  }

  void _onLook() {
    if (!_acts.isLookedAt.value) return;
    _begun.forEach(_note);
    _begun.clear();
  }

  void _note(String failure) {
    if (!_isClosed) {
      _made.value = {..._made.value, (_acts.machine.id, failure)};
    }
  }

  WayOut wayOutOf(ChatFailure failure, MachineInfo info) => WayOut.of(
    failure,
    info: info,
    isPhone: _isPhone,
    hasBilling: accountOf(failure)?.billingUrl != null,
    now: _ref.read(nowProvider)(),
    isRepaired: _isRepaired(failure),
  );

  /// Whatever the user has changed here, or in the settings.
  bool _isRepaired(ChatFailure failure) {
    if (_made.value.contains((_acts.machine.id, failure.id))) return true;
    if (!_isPhone) return false;
    bool works(ProviderView account) =>
        account.isConfigured && account.problem == null;
    final account = accountOf(failure);
    return switch (failure.kind) {
      FailureKind.noAccount when failure.provider == null =>
        _ref.read(thisPhoneProvider).accounts.all.value.any(works),
      FailureKind.noAccount ||
      FailureKind.accountRefused ||
      FailureKind.noCredit => account != null && works(account),
      _ => false,
    };
  }

  bool get _isPhone => _acts.machine.kind == MachineKind.phone;

  /// The account that failed, if it is one of this phone.
  ProviderView? accountOf(ChatFailure failure) {
    final provider = failure.provider;
    if (provider == null || !_isPhone) return null;
    for (final account in _ref.read(thisPhoneProvider).accounts.all.value) {
      if (account.id == provider || account.name == provider) return account;
    }
    return null;
  }

  Future<void> take(Remedy remedy, ChatFailure failure) async {
    switch (remedy) {
      case Remedy.addAccount:
        _begun.add(failure.id);
        _page.cover(const AddAccountCover());
      case Remedy.openAccount:
        _begun.add(failure.id);
        _page.cover(
          SettingsCover([
            const AccountsSpot(),
            if (accountOf(failure) case final account?) AccountSpot(account.id),
          ]),
        );
      case Remedy.openBilling:
        final page = accountOf(failure)?.billingUrl;
        if (page == null) return;
        final wasThere = await _acts.perform(
          () => _ref.read(outsideProvider).browse(page),
        );
        if (wasThere) _note(failure.id);
      case Remedy.chooseModel:
        _acts.chooseModel(onChosen: () => _note(failure.id));
      case Remedy.tryAgain || Remedy.goOn:
        await _acts.perform(() => _again(failure), key: failure.id);
      case Remedy.summarize:
        await _acts.perform(() async {
          await _acts.handle.compact();
          await _again(failure);
        }, key: failure.id);
      case Remedy.newChat:
        startChat(_page, _ref, agent: _acts.handle.details.value.agent);
    }
  }

  /// What the agent has already done must not happen twice.
  Future<void> _again(ChatFailure failure) async {
    if (failure.canContinue) return _acts.handle.goOn();
    if (failure.canRetry) return _acts.sayAgain();
    // This machine only goes on when the user says so.
    _acts.askToContinue();
  }
}
