import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'company_list.dart';
import 'company_page.dart';
import 'connected_page.dart';
import 'missing_models.dart';
import 'own_server_page.dart';

/// Connects an account: first which company, then how, then what the agents
/// will think with. Without [providerId] the user chooses a company.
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

  void _onConnected(String providerId, [SwappedModels? swapped]) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _connected = providerId;
      _swapped = swapped;
    });
  }

  void _close() => AppNavigator.of(context).uncover();

  Widget _stepFor(String id) {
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
    final isFirst = widget.providerId != null;
    return isServer
        ? OwnServerPage(
            account: account,
            onClose: isFirst ? _close : null,
            onConnected: _onConnected,
          )
        : CompanyPage(
            providerId: id,
            onClose: isFirst ? _close : null,
            onConnected: _onConnected,
          );
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds when the phone has started.
    ref.watch(thisPhoneProvider).state.watch(context);
    final chosen = widget.providerId ?? _chosen;
    final connected = _connected;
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
              if (widget.providerId == null)
                fcPage(
                  key: const ValueKey('companies'),
                  child: CompanyList(
                    onClose: _close,
                    onChosen: (id) => setState(() => _chosen = id),
                  ),
                ),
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
            }
          },
        ),
      ),
    );
  }
}
