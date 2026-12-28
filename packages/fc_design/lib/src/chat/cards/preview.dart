import 'package:flutter/widgets.dart';

import '../../controls/feedback/surfaces.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../attachments/attachment.dart';
import '../attachments/chip.dart';
import '../markdown/direction.dart';
import '../output/code_text.dart';
import '../output/diff.dart';
import '../strings.dart';
import 'clamp.dart';

/// Exactly what will happen if the user says yes.
@immutable
sealed class FcPreview {
  const FcPreview();
}

/// A message to somebody.
final class FcMessagePreview extends FcPreview {
  const FcMessagePreview({
    required this.to,
    required this.text,
    this.subject,
    this.from,
    this.attachments = const [],
  });

  /// "Ana · WhatsApp". Every receiver is named.
  final String to;
  final String? subject;

  /// Shown in full on a tap, whatever its length.
  final String text;

  /// The account it is sent from, if there are several.
  final String? from;
  final List<FcAttachment> attachments;
}

/// Something in plain words: an event, a place, a search.
final class FcTextPreview extends FcPreview {
  const FcTextPreview(this.text, {this.title});

  final String text;

  /// What it belongs to, in smaller letters above it.
  final String? title;
}

/// A command in a shell.
final class FcCommandPreview extends FcPreview {
  const FcCommandPreview(this.command, {this.folder, this.language = 'bash'});

  final String command;

  /// Where it runs.
  final String? folder;
  final String language;
}

/// Changes to files.
final class FcChangePreview extends FcPreview {
  const FcChangePreview(this.patch, {this.title});

  /// In the unified format.
  final String patch;

  /// The name of the file, if [patch] does not say it.
  final String? title;
}

/// Anything else as names and values: "Amount", "€48".
final class FcFactsPreview extends FcPreview {
  const FcFactsPreview(this.facts, {this.title});

  final String? title;
  final List<(String name, String value)> facts;
}

class PreviewView extends StatelessWidget {
  const PreviewView(this.preview, {super.key});

  final FcPreview preview;

  /// Four lines of code or five of text, then a button for the rest.
  static const double _height = 104;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    final colors = context.colors;
    final quiet = type.footnote.copyWith(color: colors.textSecondary);
    if (preview case FcChangePreview(:final patch, :final title)) {
      return FcDiff(patch: patch, title: title, preview: 8);
    }
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: FcWell(
        padding: const EdgeInsets.fromLTRB(FcSpace.x3, 10, FcSpace.x3, 10),
        child: SizedBox(
          width: double.infinity,
          child: switch (preview) {
            FcMessagePreview(
              :final to,
              :final from,
              :final subject,
              :final text,
              :final attachments,
            ) =>
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  WholeWords(context.chatStrings.to(to), style: quiet),
                  if (from != null) WholeWords(from, style: quiet),
                  if (subject != null)
                    Padding(
                      padding: const EdgeInsets.only(top: FcSpace.x1),
                      child: NaturalText(subject, style: type.headline),
                    ),
                  if (text.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: FcSpace.x1),
                      child: _words(context, text),
                    ),
                  if (attachments.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: FcSpace.x2),
                      child: Wrap(
                        spacing: FcSpace.x2,
                        runSpacing: FcSpace.x2,
                        children: [
                          for (final one in attachments)
                            FcAttachmentChip(attachment: one),
                        ],
                      ),
                    ),
                ],
              ),
            FcTextPreview(:final text, :final title) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: FcSpace.x1,
              children: [
                if (title != null) WholeWords(title, style: quiet),
                _words(context, text),
              ],
            ),
            FcCommandPreview(:final command, :final folder, :final language) =>
              Directionality(
                textDirection: TextDirection.ltr,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (folder != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: FcSpace.x1),
                        child: WholeWords(folder, style: quiet),
                      ),
                    Clamp(
                      height: _height,
                      // Broken into lines: what cannot be seen cannot be approved.
                      child: CodeText(
                        code: command,
                        language: language,
                        softWrap: true,
                      ),
                    ),
                  ],
                ),
              ),
            FcFactsPreview(:final title, :final facts) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: FcSpace.x1,
              children: [
                if (title != null)
                  NaturalText.label(title, style: type.headline),
                for (final (name, value) in facts) _Fact(name, value),
              ],
            ),
            FcChangePreview() => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }

  /// What an agent wrote, or lines of the app with names in them.
  static Widget _words(BuildContext context, String text) {
    final direction = labelDirectionOf(text, Directionality.of(context));
    return Clamp(
      height: _height,
      child: WholeWords.ordered(
        text,
        ordered: inOwnOrder(text, direction),
        textDirection: direction,
        style: context.type.body.copyWith(color: context.colors.text),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value);

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 14;
    final label = WholeWords(
      name,
      style: type.callout.copyWith(color: context.colors.textSecondary),
    );
    final text = NaturalText.label(
      value,
      textAlign: switch (Directionality.of(context)) {
        _ when stacked => null,
        TextDirection.ltr => TextAlign.right,
        TextDirection.rtl => TextAlign.left,
      },
      style: type.callout.copyWith(
        color: context.colors.text,
        fontWeight: type.headline.fontWeight,
      ),
    );
    return MergeSemantics(
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, text],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: FcSpace.x3,
              children: [
                label,
                Expanded(child: text),
              ],
            ),
    );
  }
}
