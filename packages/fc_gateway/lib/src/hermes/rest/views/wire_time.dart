/// Times as Hermes writes them in its JSON files: ISO 8601 with a numeric
/// offset. Lists of sessions use epoch seconds instead.
String? isoTime(DateTime? time) {
  if (time == null) return null;
  final text = time.toUtc().toIso8601String();
  return '${text.substring(0, text.length - 1)}+00:00';
}
