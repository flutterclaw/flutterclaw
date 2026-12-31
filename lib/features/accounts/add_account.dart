import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'built_in_page.dart';
import 'companies.dart';
import 'company_list.dart';
import 'company_page.dart';
import 'connected_page.dart';
import 'first_account.dart';
import 'missing_models.dart';
import 'open_models_page.dart';
import 'own_server_page.dart';

/// Connects an account: first which company, then how, then what the agents
/// will think with. Without [providerId] the user chooses a company: from a few
/// while nothing is connected, and from all of them afterwards.
class AddAccount extends ConsumerStatefulWidget {
  const AddAccount({this.providerId, super.key});

  final String? providerId;

  @override
  ConsumerState<AddAccount> createState() => _AddAccountState();
}

class _AddAccountState extends ConsumerState<AddAccount> {
  final _navigator = GlobalKey<NavigatorState>();

  /// The company that was chosen from the list, or [CompanyList.ownServer].
  String? _chosen;
  String? _connected;
  SwappedModels? _swapped;

  /// Whether nothing was connected when the accounts became known. Kept, so
  /// that the pages below stay as they are while the first one connects.
  bool? _isFirstAccount;

  /// Whoever has nothing yet has asked for the whole list.
  bool _wantsAll = false;

  void _onConnected(String providerId, [SwappedModels? swapped]) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _connected = providerId;
      _swapped = swapped;
    });
  }

  void _close() => AppNavigator.of(context).uncover();

  Widget _stepFor(String id) {
    if (companyOf(id).isBuiltIn) {
      return BuiltInPage(
        onClose: widget.providerId != null ? _close : null,
        onConnected: _onConnected,
      );
    }
    if (companyOf(id).isDownloaded) {
      return OpenModelsPage(
        onClose: widget.providerId != null ? _close : null,
        onConnected: _onConnected,
      );
    }
    final account = ref
        .read(thisPhoneProvider)
        .accounts
        .all
        .value
        .where((view) => view.id == id)
        .firstOrNull;
    // A server of one's own needs an address, not an account.
    final isServer =
        id == CompanyList.ownServer ||
        (account != null &&
            (account.isCustom ||
                account.auth.difference(const {ProviderAuth.apiKey}).length ==
                        1 &&
                    account.auth.contains(ProviderAuth.none)));
    final opensHere = widget.providerId != null;
    return isServer
        ? OwnServerPage(
            account: account,
            onClose: opensHere ? _close : null,
            onConnected: _onConnected,
          )
        : CompanyPage(
            providerId: id,
            isFirstAccount: _isFirstAccount ?? false,
            onClose: opensHere ? _close : null,
            onConnected: _onConnected,
          );
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds when the phone has started.
    ref.watch(thisPhoneProvider).state.watch(context);
    final chosen = widget.providerId ?? _chosen;
    final connected = _connected;
    final all = ref.watch(thisPhoneProvider).accounts.all.watch(context);
    if (all.isNotEmpty) {
      _isFirstAccount ??= !all.any((account) => account.isConfigured);
    }
    final suggested = suggestedCompanies(all);
    final isShort =
        (_isFirstAccount ?? false) &&
        (suggested.easiest != null || suggested.others.isNotEmpty);
    // One that is connected is not signed in to again: its page says what it
    // does and lets the user change it.
    void choose(String id) {
      if (all.any((account) => account.id == id && account.isConfigured)) {
        AppNavigator.of(context)
          ..uncover()
          ..cover(SettingsCover([const AccountsSpot(), AccountSpot(id)]));
      } else {
        setState(() => _chosen = id);
      }
    }

    return PhoneGate(
      title: context.words.accountsAdd,
      child: NavigatorPopHandler<Object?>(
        onPopWithResult: (_) => _navigator.currentState?.maybePop(),
        child: Navigator(
          key: _navigator,
          pages: [
            if (connected != null)
              fcPage(
                key: const ValueKey('connected'),
                child: ConnectedPage(
                  providerId: connected,
                  swapped: _swapped,
                  onClose: _close,
                ),
              )
            else ...[
              if (widget.providerId == null) ...[
                if (isShort)
                  fcPage(
                    key: const ValueKey('first'),
                    child: FirstAccount(
                      easiest: suggested.easiest,
                      others: suggested.others,
                      builtIn: all
                          .where((view) => companyOf(view.id).isBuiltIn)
                          .firstOrNull,
                      downloaded: all
                          .where((view) => companyOf(view.id).isDownloaded)
                          .firstOrNull,
                      onChosen: choose,
                      onAll: () => setState(() => _wantsAll = true),
                      onClose: _close,
                    ),
                  ),
                if (!isShort || _wantsAll)
                  fcPage(
                    key: const ValueKey('companies'),
                    child: CompanyList(
                      onClose: isShort ? null : _close,
                      onChosen: choose,
                    ),
                  ),
              ],
              if (chosen != null)
                fcPage(
                  key: ValueKey('company $chosen'),
                  child: _stepFor(chosen),
                ),
            ],
          ],
          onDidRemovePage: (page) {
            if (page.key == ValueKey('company $_chosen')) {
              setState(() => _chosen = null);
            } else if (page.key == const ValueKey('companies')) {
              setState(() => _wantsAll = false);
            }
          },
        ),
      ),
    );
  }
}
