import 'dart:math' as math;
import 'dart:ui' show SemanticsValidationResult;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoTextField, OverlayVisibilityMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/edge_frame.dart';
import '../../app/strings.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/text_width.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../ground.dart';
import '../lists/row_surface.dart';
import '../lists/rows.dart';
import 'code_field.dart';
import 'field_core.dart';
import 'support_text.dart';
import 'text_field.dart';

/// The bare field of iOS with the settings all of ours share.
class _Field extends StatelessWidget {
  const _Field({
    required this.parts,
    required this.hint,
    required this.secret,
    required this.lines,
    required this.maxLines,
    required this.keyboardType,
    required this.textInputAction,
    required this.autofillHints,
    required this.autocorrect,
    required this.onChanged,
    required this.onSubmitted,
    required this.autofocus,
    required this.enabled,
    required this.textCapitalization,
    this.isCode = false,
    this.padding = EdgeInsets.zero,
    this.atEnd = false,
    this.isBar = false,
  });

  final FieldParts parts;
  final String? hint;
  final bool secret;
  final int lines;
  final int? maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final bool autocorrect;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final bool enabled;
  final TextCapitalization textCapitalization;
  final bool isCode;
  final EdgeInsetsGeometry padding;

  /// The text stands at the end edge of the row, whatever its own direction is.
  final bool atEnd;

  /// It stays one line high, between its symbols.
  final bool isBar;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final style = DefaultTextStyle.of(context).style.merge(
      fc.type.body.copyWith(
        color: enabled ? fc.colors.text : fc.colors.textTertiary,
      ),
    );
    // A hint is text to be read: the color for what is turned off is too faint.
    final hintStyle = fc.type.body.copyWith(color: fc.colors.textSecondary);
    final isOneLine = secret || (maxLines ?? lines) == 1;
    final hintLines = linesOfHint(context, isOneLine: isOneLine);
    final height = isBar
        ? (min: 1, max: 1, keyboardType: keyboardType)
        : heightOfField(
            context,
            secret: secret,
            lines: lines,
            maxLines: maxLines,
            keyboardType: keyboardType,
          );
    final around = Directionality.of(context);
    final hintDirection = isCode ? directionOfCodeHint(hint, around) : around;
    final field = TypedDirection(
      text: parts.controller,
      builder: (context, direction) => Directionality(
        // Its hint has no direction of its own.
        textDirection: hintDirection,
        child: CupertinoTextField(
          textDirection: direction ?? (isCode ? TextDirection.ltr : around),
          textAlign: atEnd
              ? around == TextDirection.ltr
                    ? TextAlign.right
                    : TextAlign.left
              : isCode
              ? startEdge(around)
              : TextAlign.start,
          controller: parts.controller,
          focusNode: parts.focusNode,
          scrollPadding: fieldScrollPadding(context),
          decoration: null,
          padding: padding.resolve(around),
          placeholder: hintLines == null ? hint : null,
          placeholderStyle: hintStyle,
          style: style,
          cursorColor: fc.colors.accent,
          obscureText: parts.obscured,
          minLines: height.min,
          maxLines: height.max,
          // In the middle, a hint that is longer than the field would start too low.
          textAlignVertical: isOneLine ? null : TextAlignVertical.top,
          keyboardType: height.keyboardType,
          keyboardAppearance: fc.colors.brightness,
          textInputAction: textInputAction,
          textCapitalization: textCapitalization,
          autofillHints: enabled ? autofillHints : null,
          autocorrect: autocorrect && !secret,
          enableSuggestions: !secret,
          enableIMEPersonalizedLearning: !secret,
          smartDashesType: autocorrect && !secret
              ? null
              : SmartDashesType.disabled,
          smartQuotesType: autocorrect && !secret
              ? null
              : SmartQuotesType.disabled,
          inputFormatters: parts.formatters,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          autofocus: autofocus,
          enabled: enabled,
          clearButtonMode: OverlayVisibilityMode.never,
        ),
      ),
    );
    if (hint == null || hintLines == null) return field;
    // The placeholder of the library has no more lines than the text.
    return Semantics(
      hint: hint,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              excludeFromSemantics: true,
              onTap: enabled ? parts.focusNode.requestFocus : null,
            ),
          ),
          IgnorePointer(
            child: ExcludeSemantics(
              child: ListenableBuilder(
                listenable: parts.controller,
                // Keeps its height, or the page would move with the first letter.
                builder: (context, child) => Visibility.maintain(
                  visible: parts.controller.text.isEmpty,
                  child: child!,
                ),
                child: Padding(
                  padding: padding,
                  child: LayoutBuilder(
                    builder: (context, room) {
                      final usual = style.merge(hintStyle);
                      return WholeWords(
                        hint!,
                        maxLines: isBar ? 1 : hintLines,
                        textDirection: hintDirection,
                        textAlign: startEdge(around),
                        // A bar has one line for all of them.
                        style: (isBar ? styleToFit : styleToFitWords)(
                          context,
                          hint!,
                          usual,
                          room.maxWidth,
                        ),
                        // On the line of what is written there.
                        strutStyle: StrutStyle.fromTextStyle(
                          usual,
                          forceStrutHeight: true,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          field,
        ],
      ),
    );
  }
}

/// A name above a filled field.
class AppleTextField extends StatelessWidget {
  const AppleTextField(this.field, this.parts, {super.key});

  final FcTextField field;
  final FieldParts parts;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final invalid = field.error != null;
    final danger = fc.colors.tone(FcTone.danger);
    final isRow = OnGroups.of(context) && !InCard.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (field.label case final label?)
          Padding(
            padding: const EdgeInsets.fromLTRB(FcSpace.x4, 0, FcSpace.x4, 6),
            // The field itself says its name to screen readers.
            child: ExcludeSemantics(
              child: WholeWords(
                label,
                style: fc.type.callout.copyWith(
                  color: fc.colors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        Semantics(
          label: field.label,
          validationResult: invalid
              ? SemanticsValidationResult.invalid
              : SemanticsValidationResult.none,
          child: AnimatedContainer(
            duration: fc.motion.duration(FcMove.fade),
            // The border is always there, or the text would move when it comes.
            decoration: ShapeDecoration(
              // Between groups of rows it looks like one of them.
              color: isRow ? fc.colors.card : fc.colors.fill,
              shape: fc.shape.rounded(
                isRow ? fc.shape.group : fc.shape.field,
                side: BorderSide(
                  color: invalid
                      ? danger.ink
                      : fc.colors.highContrast
                      ? fc.colors.outline
                      : fc.colors.line.withValues(alpha: 0),
                  width: 1.5,
                ),
              ),
            ),
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                if (field.icon case final icon?)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: FcSpace.x4,
                    ),
                    child: FcIconView(
                      icon,
                      size: symbolSize(context, 20),
                      color: fc.colors.textSecondary,
                    ),
                  ),
                Expanded(
                  child: _Field(
                    parts: parts,
                    hint: field.hint,
                    secret: field.secret,
                    lines: field.lines,
                    maxLines: field.maxLines,
                    keyboardType: field.keyboardType,
                    textInputAction: field.textInputAction,
                    autofillHints: field.autofillHints,
                    autocorrect: field.autocorrect,
                    onChanged: field.onChanged,
                    onSubmitted: field.onSubmitted,
                    autofocus: field.autofocus,
                    enabled: field.enabled,
                    textCapitalization: field.textCapitalization,
                    isCode: field.isCode,
                    // The whole height takes the tap.
                    padding: EdgeInsetsDirectional.fromSTEB(
                      field.icon == null ? FcSpace.x4 : FcSpace.x3,
                      13,
                      parts.tools.isEmpty ? FcSpace.x4 : FcSpace.x1,
                      13,
                    ),
                  ),
                ),
                if (parts.tools.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: FcSpace.x1),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: parts.tools,
                    ),
                  ),
              ],
            ),
          ),
        ),
        SupportText(
          help: field.help,
          error: field.error,
          padding: const EdgeInsets.fromLTRB(FcSpace.x4, 6, FcSpace.x4, 0),
        ),
      ],
    );
  }
}

/// A capsule with a magnifying glass.
class AppleSearchField extends StatelessWidget {
  const AppleSearchField(this.field, this.parts, {super.key});

  final FcSearchField field;
  final FieldParts parts;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fc.colors.fill,
        shape: const StadiumBorder(),
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: FcSpace.x3),
            child: FcIconView(
              FcIcon.search,
              size: symbolSize(context, 18),
              color: fc.colors.textSecondary,
            ),
          ),
          Expanded(
            child: _Field(
              parts: parts,
              hint: field.hint,
              secret: false,
              lines: 1,
              maxLines: 1,
              keyboardType: null,
              textInputAction: TextInputAction.search,
              autofillHints: null,
              autocorrect: false,
              onChanged: field.onChanged,
              onSubmitted: field.onSubmitted,
              autofocus: field.autofocus,
              enabled: true,
              textCapitalization: TextCapitalization.none,
              padding: const EdgeInsetsDirectional.fromSTEB(6, 11, 6, 11),
              isBar: true,
            ),
          ),
          ...parts.tools,
        ],
      ),
    );
  }
}

/// A row of a form: the name in front, the text after it. Below each other with
/// large text or a long name.
class AppleFieldRow extends StatelessWidget {
  const AppleFieldRow(this.row, this.parts, {super.key});

  final FcFieldRow row;
  final FieldParts parts;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    return LayoutBuilder(
      builder: (context, room) => _build(context, scale, room.maxWidth),
    );
  }

  /// Whether the hint has room beside the name, also next to a button that comes
  /// and goes: a field that moves while somebody writes would lose the keyboard.
  bool _hintFits(BuildContext context, double scale, double room) {
    final hint = row.hint;
    if (hint == null) return true;
    final type = context.type;
    final paste = row.pasteButton
        ? widthOfText(context, context.strings.paste, type.callout) + FcSpace.x6
        : 0;
    final trailing = row.trailing == null ? 0 : FcSpace.x12;
    final label = widthOfText(context, row.label, type.body);
    return math.max(_nameWidth * scale, label) +
            trailing +
            widthOfText(context, hint, type.body) +
            paste +
            2 * FcSpace.x4 +
            2 * FcSpace.x3 <=
        room;
  }

  /// The names of a form are as wide as each other.
  static const double _nameWidth = 92;

  Widget _build(BuildContext context, double scale, double room) {
    final fc = context.fc;
    final stacked =
        scale > 1.35 ||
        row.label.length > 16 ||
        row.lines > 1 ||
        !_hintFits(context, scale, room);
    final label = ExcludeSemantics(
      child: WholeWords(
        row.label,
        style: (stacked ? fc.type.callout : fc.type.body).copyWith(
          color: stacked ? fc.colors.textSecondary : fc.colors.text,
        ),
      ),
    );
    final field = _Field(
      parts: parts,
      hint: row.hint,
      secret: row.secret,
      lines: row.lines,
      maxLines: row.maxLines,
      keyboardType: row.keyboardType,
      textInputAction: row.textInputAction,
      autofillHints: row.autofillHints,
      autocorrect: row.autocorrect,
      onChanged: row.onChanged,
      onSubmitted: row.onSubmitted,
      autofocus: row.autofocus,
      enabled: row.enabled,
      textCapitalization: row.textCapitalization,
      isCode: row.isCode,
      padding: stacked
          ? const EdgeInsets.only(top: 2, bottom: 10)
          : const EdgeInsets.symmetric(vertical: 15),
      atEnd: row.isValue && !stacked,
    );
    return FcRowSurface(
      padding: EdgeInsetsDirectional.only(
        start: FcSpace.x4,
        end: parts.tools.isEmpty ? FcSpace.x4 : FcSpace.x1,
      ),
      child: Semantics(
        label: row.label,
        validationResult: row.error == null
            ? SemanticsValidationResult.none
            : SemanticsValidationResult.invalid,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: FcSpace.x3,
              children: [
                if (!stacked)
                  ConstrainedBox(
                    constraints: BoxConstraints(minWidth: _nameWidth * scale),
                    child: label,
                  ),
                Expanded(
                  child: stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 9),
                              child: label,
                            ),
                            field,
                          ],
                        )
                      : field,
                ),
                if (parts.tools.isNotEmpty)
                  Row(mainAxisSize: MainAxisSize.min, children: parts.tools),
              ],
            ),
            SupportText(
              help: null,
              error: row.error,
              padding: const EdgeInsets.only(bottom: FcSpace.x3),
            ),
          ],
        ),
      ),
    );
  }
}
