import 'dart:io';

import 'package:logging/logging.dart';

import '../model/model_info.dart';
import '../model/request.dart';
import '../provider/provider.dart';
import 'model_table.dart';

final Logger _log = Logger('fc.llm.catalog');

/// The models of the user's own servers as they were listed last.
///
/// Without them, a server would be asked again after every start of the app, or
/// its models would be described by a guess.
final class KeptModels {
  /// Without a [file] nothing is kept.
  KeptModels(this._file);

  final File? _file;
  late final Map<String, List<ModelInfo>> _all = _load();

  /// Null when [provider] was never listed at this address.
  Map<String, ModelInfo>? read(ProviderConfig provider) {
    final models = _all[_keyOf(provider)];
    return models == null
        ? null
        : {for (final model in models) model.ref.model: model};
  }

  void write(ProviderConfig provider, Iterable<ModelInfo> models) {
    final file = _file;
    if (file == null) return;
    final prefix = '${provider.id} ';
    _all
      ..removeWhere((key, _) => key.startsWith(prefix))
      ..[_keyOf(provider)] = [
        for (final model in models)
          if (!model.ref.model.contains(RegExp(r'[|\n\r]'))) model,
      ];
    try {
      file.parent.createSync(recursive: true);
      File('${file.path}.new')
        ..writeAsStringSync(encodeTable(_all), flush: true)
        ..renameSync(file.path);
    } on FileSystemException catch (error) {
      _log.warning('Cannot keep a list of models: ${error.message}');
    }
  }

  // By the whole address: another path there may be nothing, or another server.
  static String _keyOf(ProviderConfig provider) =>
      '${provider.id} ${provider.baseUrl}';

  Map<String, List<ModelInfo>> _load() {
    final String text;
    try {
      text = _file?.readAsStringSync() ?? '';
    } on FileSystemException {
      return {}; // Nothing was listed yet.
    }
    final table = ModelTable(text);
    return {
      for (final key in table.providers)
        key: [
          for (final MapEntry(key: id, value: model) in table.of(key).entries)
            ModelInfo(
              ref: ModelRef(key.split(' ').first, id),
              name: model.name,
              contextWindow: model.contextWindow,
              maxOutput: model.maxOutput,
              efforts: model.efforts,
              supportsTools: model.supportsTools,
              supportsTemperature: model.supportsTemperature,
              inputs: model.inputs,
              price: model.price,
              isEstimate: model.isEstimate,
            ),
        ],
    };
  }
}
