import 'dart:io';

import 'package:logging/logging.dart';

import '../model/media_work.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import '../provider/provider.dart';
import 'estimates.dart';
import 'listed_media.dart';
import 'model_table.dart';

final Logger _log = Logger('fc.llm.catalog');

/// The models of the user's own servers as they were listed last, and of other
/// providers those that they told a default level of thinking for.
///
/// Without them, a server would be asked again after every start of the app, or
/// its models would be described by a guess.
final class KeptModels {
  /// Without a [file] nothing is kept.
  KeptModels(this._file);

  final File? _file;
  late final Map<String, Map<String, ModelInfo>> _all = _load();

  /// Null when [provider] was never listed at this address.
  Map<String, ModelInfo>? read(ProviderConfig provider) =>
      _all[_keyOf(provider)];

  /// The models for media work that [provider] listed at this address.
  ListedMedia readMedia(ProviderConfig provider) => {
    for (final task in MediaTask.values)
      task: [...?_all[_keyOf(provider, task)]?.keys],
  };

  void write(
    ProviderConfig provider,
    Iterable<ModelInfo> models, {
    ListedMedia media = const {},
  }) {
    final file = _file;
    if (file == null) return;
    final prefix = '${provider.id} ';
    _all
      ..removeWhere((key, _) => key.startsWith(prefix))
      ..[_keyOf(provider)] = _writable(models);
    for (final MapEntry(key: task, value: ids) in media.entries) {
      if (ids.isEmpty) continue;
      // Only their names count.
      _all[_keyOf(provider, task)] = _writable([
        for (final id in ids)
          estimateModel(ModelRef(provider.id, id), isLocal: false),
      ]);
    }
    try {
      file.parent.createSync(recursive: true);
      File('${file.path}.new')
        ..writeAsStringSync(
          encodeTable({
            for (final MapEntry(:key, :value) in _all.entries)
              key: [...value.values],
          }),
          flush: true,
        )
        ..renameSync(file.path);
    } on FileSystemException catch (error) {
      _log.warning('Cannot keep a list of models: ${error.message}');
    }
  }

  // By the whole address: another path there may be nothing, or another server.
  static String _keyOf(ProviderConfig provider, [MediaTask? task]) =>
      [provider.id, '${provider.baseUrl}', ?task?.name].join(' ');

  static Map<String, ModelInfo> _writable(Iterable<ModelInfo> models) => {
    for (final model in models)
      if (!model.ref.model.contains(RegExp(r'[|\n\r]'))) model.ref.model: model,
  };

  Map<String, Map<String, ModelInfo>> _load() {
    final String text;
    try {
      text = _file?.readAsStringSync() ?? '';
    } on FileSystemException {
      return {}; // Nothing was listed yet.
    }
    final table = ModelTable(text);
    return {
      for (final key in table.providers)
        key: {
          for (final MapEntry(key: id, value: model) in table.of(key).entries)
            id: ModelInfo(
              ref: ModelRef(key.split(' ').first, id),
              name: model.name,
              contextWindow: model.contextWindow,
              maxOutput: model.maxOutput,
              efforts: model.efforts,
              defaultEffort: model.defaultEffort,
              supportsTools: model.supportsTools,
              supportsTemperature: model.supportsTemperature,
              inputs: model.inputs,
              price: model.price,
              isEstimate: model.isEstimate,
              isSaidToTrain: model.isSaidToTrain,
            ),
        },
    };
  }
}
