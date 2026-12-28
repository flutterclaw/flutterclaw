import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

import 'lost_answer.dart';

/// Something the user chose or took. The file is ours.
final class ChosenFile {
  const ChosenFile({required this.path, required this.name, this.mimeType});

  final String path;
  final String name;
  final String? mimeType;
}

/// The pickers of the system. Nothing chosen is an empty answer; everything else
/// comes as the exception of the plugin.
abstract interface class SystemPickers {
  Future<List<ChosenFile>> files({required bool several});

  /// Pictures and videos.
  Future<List<ChosenFile>> media({required bool several});

  Future<ChosenFile?> photo();

  /// The answer of [media] or [photo] to a process that the system has ended.
  /// Empty when there is none, or not yet.
  Future<List<ChosenFile>> lost();

  /// False when the user chose no place.
  Future<bool> save({
    required String name,
    required String mimeType,
    required Stream<Uint8List> data,
  });

  /// Whether [save] takes the data piece by piece. Otherwise all of it is in
  /// memory twice.
  bool get savesInPieces;
}

/// file_picker and image_picker.
final class PluginPickers implements SystemPickers {
  PluginPickers();

  late final ImagePicker _images = ImagePicker();

  @override
  Future<List<ChosenFile>> files({required bool several}) async {
    final picked = await unlessLost(
      several
          ? FilePicker.pickFiles()
          : FilePicker.pickFile().then((file) => [?file]),
      orElse: _lost,
    );
    return [
      for (final file in picked)
        if (file.path case final path?) ChosenFile(path: path, name: file.name),
    ];
  }

  @override
  Future<List<ChosenFile>> media({required bool several}) async {
    // Without all metadata, iOS asks for no access to the library.
    final picked = await unlessLost(
      several
          ? _images.pickMultipleMedia(requestFullMetadata: false)
          : _images
                .pickMedia(requestFullMetadata: false)
                .then((file) => [?file]),
      orElse: () => foundAgain(_images),
    );
    return [for (final file in picked) _chosen(file)];
  }

  @override
  Future<ChosenFile?> photo() async {
    final file = await unlessLost(
      _images.pickImage(source: ImageSource.camera, requestFullMetadata: false),
      orElse: () async => (await foundAgain(_images)).lastOrNull,
    );
    return file == null ? null : _chosen(file);
  }

  @override
  Future<List<ChosenFile>> lost() async {
    final lost = await _images.retrieveLostData();
    return [for (final file in lost.files ?? const <XFile>[]) _chosen(file)];
  }

  static Never _lost() => throw const AnswerLost();

  static ChosenFile _chosen(XFile file) =>
      ChosenFile(path: file.path, name: file.name, mimeType: file.mimeType);

  @override
  bool get savesInPieces => FilePicker.supportsSaveFileFromStream;

  @override
  Future<bool> save({
    required String name,
    required String mimeType,
    required Stream<Uint8List> data,
  }) async {
    if (savesInPieces) {
      final place = await unlessLost(
        FilePicker.saveFileFromStream(
          fileName: name,
          data: data,
          mimeType: mimeType,
        ),
        orElse: _lost,
      );
      return place != null;
    }
    final bytes = BytesBuilder(copy: false);
    await data.forEach(bytes.add);
    final place = await unlessLost(
      FilePicker.saveFile(
        fileName: name,
        bytes: bytes.takeBytes(),
        mimeType: mimeType,
      ),
      orElse: _lost,
    );
    return place != null;
  }
}
