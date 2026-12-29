import 'rich_text.dart';

/// Writes out what a messenger has no style for: addresses stand behind their
/// links and quoted lines start with `>`. Call it before splitting, because the
/// text grows.
RichText writtenOut(RichText content) {
  final out = content.withAddresses();
  return out.insert([
    for (final span in out.spans)
      if (span.style == TextStyleKind.quote)
        for (var i = span.start; i < span.end; i++)
          if (i == span.start || out.text[i - 1] == '\n') (i, '> '),
  ]);
}
