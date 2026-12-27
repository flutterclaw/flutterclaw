/// A document that cannot be read as text, with a sentence for the model.
final class DocumentProblem implements Exception {
  const DocumentProblem(this.message);

  final String message;

  @override
  String toString() => 'DocumentProblem: $message';
}
