import 'package:meta/meta.dart';

/// A file that belongs to a message, wherever its bytes are.
@immutable
abstract class ChatFile {
  const ChatFile({
    required this.id,
    required this.name,
    required this.mimeType,
    this.size,
    this.width,
    this.height,
    this.duration,
  });

  /// Names the bytes, for a cache. The same id never stands for other bytes.
  final String id;
  final String name;
  final String mimeType;

  /// In bytes. Null when unknown.
  final int? size;

  /// Of a picture or video, in pixels.
  final int? width;
  final int? height;

  /// Of a sound or video.
  final Duration? duration;

  bool get isImage => mimeType.startsWith('image/');

  /// Reads the bytes, from the machine if they are not on this phone. Throws a
  /// `Trouble`.
  Stream<List<int>> open();
}

/// A file on this phone that the user wants to send. It must stay where it is
/// until it was sent; the outbox makes a copy of what the system may take away.
final class LocalFile extends ChatFile {
  const LocalFile({
    required super.id,
    required super.name,
    required super.mimeType,
    required this.path,
    required int super.size,
    super.width,
    super.height,
    super.duration,
    required this._read,
  });

  final String path;
  final Stream<List<int>> Function(String path) _read;

  @override
  Stream<List<int>> open() => _read(path);
}
