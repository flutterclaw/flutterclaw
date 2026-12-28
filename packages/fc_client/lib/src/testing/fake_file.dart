import '../api/files.dart';
import '../api/trouble.dart';

/// Bytes from memory.
final class FakeFile extends ChatFile {
  const FakeFile({
    required super.id,
    required super.name,
    required super.mimeType,
    this.bytes = const [],
    super.size,
    super.width,
    super.height,
    super.duration,
    this.trouble,
  });

  final List<int> bytes;

  /// Thrown instead of giving the bytes.
  final Trouble? trouble;

  @override
  Stream<List<int>> open() async* {
    if (trouble case final trouble?) throw trouble;
    yield bytes;
  }
}
