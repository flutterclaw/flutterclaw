import 'package:fc_llm/fc_llm.dart';

import '../open_models/phone_open_models.dart';
import 'phone_built_in.dart';

/// Every model that works on this phone, for the agents.
final class ModelsOnPhone implements PhoneModel {
  const ModelsOnPhone(this._builtIn, this._open);

  final PhoneBuiltIn _builtIn;
  final PhoneOpenModels _open;

  @override
  PhoneModelState? get state => _builtIn.state;

  @override
  List<PhoneModelState> get downloadable => _open.states;

  @override
  Stream<PhoneModelEvent> answer(PhoneModelRequest request) =>
      request.model.provider == downloadedProviderId
      ? _open.answer(request)
      : _builtIn.answer(request);
}
