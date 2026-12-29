import 'dart:async';

import 'package:fc_llm/fc_llm.dart';

import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import 'chosen_models.dart';
import 'credential_vault.dart';
import 'provider_settings.dart';

/// Which companies and models are offered where the phone is. In mainland
/// China those without a license there are not, see
/// [ProviderInfo.isOfferedInChina]. What the user has already goes on working.
final class Offering {
  Offering(this._kernel, this._settings, this._vault);

  final Kernel _kernel;
  final ProviderSettings _settings;
  final CredentialVault _vault;

  StreamSubscription<void>? _statuses;

  bool get _isInChina => _kernel.host.status.isInMainlandChina;

  /// Calls [onChange] when what is offered changes: what the store of the phone
  /// says about its country comes after the start.
  void watch(void Function() onChange) {
    var was = _isInChina;
    _statuses ??= _kernel.host.statusChanges.listen((status) {
      if (status.isInMainlandChina == was) return;
      was = status.isInMainlandChina;
      onChange();
    });
  }

  Future<void> close() async {
    await _statuses?.cancel();
    _statuses = null;
  }

  /// Whether the company [id] is left out. One the user has an account at, or
  /// had one that waits for its key again, stays in sight.
  bool withholds(String id) =>
      _isInChina &&
      _settings.known(id)?.isOfferedInChina == false &&
      !_settings.isStored(id) &&
      _vault.hints(id).isEmpty;

  /// Throws when [id] may not be connected here.
  void require(String id) {
    if (!withholds(id)) return;
    throw invalid(
      'provider',
      _kernel.say(
        '{company} is not offered in mainland China, where it has no license.',
        {'company': _settings.known(id)!.name},
      ),
    );
  }

  /// Whether the model [model] is left out of what [id] offers. A server of the
  /// user's own has what they installed there, and an account at a company that
  /// is not offered here keeps all that it had.
  bool leavesOut(String id, String model) =>
      _filters(id) && isModelNotOfferedInChina(model);

  bool _filters(String id) {
    if (!_isInChina || _settings.known(id)?.isOfferedInChina != true) {
      return false;
    }
    final config = _settings.configFor(id);
    return config != null && !config.isLocal;
  }

  /// [models] of [id] without those that are left out. What the user has chosen
  /// already stays, or it would look as if it were gone.
  List<ModelInfo> of(String id, List<ModelInfo> models) {
    if (!_filters(id)) return models;
    final chosen = chosenModels(_kernel);
    return [
      for (final info in models)
        if (chosen.contains(info.ref) ||
            !isModelNotOfferedInChina(info.ref.model))
          info,
    ];
  }
}
