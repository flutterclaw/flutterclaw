import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show ProviderView;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import 'chat_acts.dart';
import 'lines/remedy.dart';

/// Brings the agent of one open chat back to work after a [ChatFailure].
final class Repairs {
  Repairs(this._acts, this._page, this._ref) {
    _acts.isLookedAt.addListener(_onLook);
  }

  final ChatActs _acts;
  final BuildContext _page;
  final WidgetRef _ref;

  /// Failures after which the user has changed something, so that the agent may
  /// be able to answer now.
  final ValueNotifier<Set<String>> made = ValueNotifier(const {});

  /// The user went elsewhere to repair these and is not back yet.
  final Set<String> _begun = {};
  bool _isClosed = false;

  void close() {
    _isClosed = true;
    _acts.isLookedAt.removeListener(_onLook);
    made.dispose();
  }

  void _onLook() {
    if (!_acts.isLookedAt.value) return;
    _begun.forEach(_note);
    _begun.clear();
  }

  void _note(String failure) {
    if (!_isClosed) made.value = {...made.value, failure};
  }

  WayOut wayOutOf(ChatFailure failure, MachineInfo info) => WayOut.of(
    failure,
    info: info,
    isPhone: _isPhone,
    hasBilling: accountOf(failure)?.billingUrl != null,
    now: _ref.read(nowProvider)(),
    isRepaired: made.value.contains(failure.id),
  );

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
