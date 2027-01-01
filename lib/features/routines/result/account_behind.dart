import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';

import '../../../app/agent_look.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart' show Accounts, ProviderView;
import '../../accounts/account_facts.dart';
import 'advice.dart';

/// The account of this phone that pays for the runs of [routine], as far as the
/// menu of models tells.
ProviderView? accountBehind(
  BuildContext context,
  Accounts accounts,
  Machine machine,
  Routine routine,
) {
  final menu = machine.models.menu.watch(context);
  final model =
      routine.model ?? agentOf(context, machine, routine.agentId).model;
  final option = model == null ? menu.usual : menu.find(model);
  return accountCalled(context, accounts, option?.provider);
}

/// The account that a failure calls [provider], by its id or by its name.
ProviderView? accountCalled(
  BuildContext context,
  Accounts accounts,
  String? provider,
) => accounts.all
    .watch(context)
    .where((account) => account.id == provider || account.name == provider)
    .firstOrNull;

/// What the user has to do with [account] before any run can work, the best
/// first. Empty when a new run may work by itself.
List<RunRemedy> remediesFor(
  BuildContext context,
  Accounts accounts,
  ProviderView? account,
) {
  if (!accounts.all.watch(context).any((account) => account.isConfigured)) {
    return const [RunRemedy.connectAccount];
  }
  return switch (account == null ? null : healthOf(account)) {
    AccountHealth.keyRefused ||
    AccountHealth.keyRestricted ||
    AccountHealth.signedOut => const [RunRemedy.openAccount],
    AccountHealth.noCredit || AccountHealth.planUsedUp => const [
      RunRemedy.openBilling,
      RunRemedy.chooseModel,
    ],
    AccountHealth.notConnected ||
    AccountHealth.failing ||
    AccountHealth.connected ||
    null => const [],
  };
}
