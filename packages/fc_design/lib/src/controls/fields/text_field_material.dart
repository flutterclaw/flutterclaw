import 'dart:math' as math;
import 'dart:ui' show SemanticsValidationResult;

import 'package:material_ui/material_ui.dart';

import '../../app/edge_frame.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/text_width.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../focus_mark.dart';
import '../ground.dart';
import '../lists/row_surface.dart';
import '../lists/rows.dart';
import 'code_field.dart';
import 'field_core.dart';
import 'support_text.dart';
import 'text_field.dart';
import 'text_menu_material.dart';

Widget? _tools(FieldParts parts) => parts.tools.isEmpty
    ? null
    : Padding(
        padding: const EdgeInsetsDirectional.only(end: FcSpace.x1),
        child: Row(mainAxisSize: MainAxisSize.min, children: parts.tools),
      );

/// The filled field of Material with rounded corners in place of its line, as in
/// the settings of Android 16.
class MaterialFcTextField extends StatelessWidget {
  const MaterialFcTextField(this.field, this.parts, {super.key});

  final FcTextField field;
  final FieldParts parts;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final around = Directionality.of(context);
    final hintDirection = field.isCode
        ? directionOfCodeHint(field.hint, around)
        : null;
    final hintLines = linesOfHint(
      context,
      isOneLine: field.secret || (field.maxLines ?? field.lines) == 1,
    );
    final invalid = field.error != null;
    final isAbove = field.label != null && hasLargeText(context);
    final height = heightOfField(
      context,
      secret: field.secret,
      lines: field.lines,
      maxLines: field.maxLines,
      keyboardType: field.keyboardType,
    );
    final danger = fc.colors.tone(FcTone.danger);
    OutlineInputBorder border(BorderSide side) => _FilledBorder(
      borderRadius: BorderRadius.circular(fc.shape.field),
      borderSide: side,
    );
    final rest = border(
      invalid
          ? BorderSide(color: danger.ink)
          : fc.colors.highContrast
          ? BorderSide(color: fc.colors.outline)
          : BorderSide(color: fc.colors.fill.withValues(alpha: 0)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isAbove) _LabelAbove(field.label!),
        Semantics(
          label: isAbove ? field.label : null,
          validationResult: invalid
              ? SemanticsValidationResult.invalid
              : SemanticsValidationResult.none,
          child: TypedDirection(
            text: parts.controller,
            builder: (context, direction) => TextField(
              textDirection:
                  direction ?? (field.isCode ? TextDirection.ltr : null),
              textAlign: field.isCode ? startEdge(around) : TextAlign.start,
              controller: parts.controller,
              focusNode: parts.focusNode,
              scrollPadding: fieldScrollPadding(context),
              decoration: InputDecoration(
                labelText: isAbove ? null : field.label,
                // Where the text will begin, not in the middle of a tall field.
                alignLabelWithHint: !field.secret && field.lines > 1,
                hintText: hintLines == null ? field.hint : null,
                hint: hintLines == null || field.hint == null
                    ? null
                    : _TallHint(
                        field.hint!,
                        lines: hintLines,
                        direction: hintDirection,
                        enabled: field.enabled,
                      ),
                hintTextDirection: hintDirection,
                filled: true,
                fillColor: context.fieldColor,
                prefixIcon: field.icon == null ? null : FcIconView(field.icon!),
                suffixIcon: _tools(parts),
                floatingLabelStyle: TextStyle(
                  color: invalid ? danger.ink : fc.colors.textSecondary,
                ),
                enabledBorder: rest,
                disabledBorder: border(BorderSide.none),
                focusedBorder: border(
                  BorderSide(
                    color: invalid ? danger.ink : fc.colors.accent,
                    // Has to be told from the line that is there without the focus.
                    width: invalid || fc.colors.highContrast
                        ? MaterialOutline.width
                        : 2,
                  ),
                ),
              ),
              // Without this it hangs from the top next to a button.
              textAlignVertical:
                  field.label == null && (field.secret || field.lines == 1)
                  ? TextAlignVertical.center
                  : null,
              cursorColor: invalid ? danger.ink : null,
              obscureText: parts.obscured,
              minLines: height.min,
              maxLines: height.max,
              keyboardType: height.keyboardType,
              textInputAction: field.textInputAction,
              textCapitalization: field.textCapitalization,
              autofillHints: field.enabled ? field.autofillHints : null,
              autocorrect: field.autocorrect && !field.secret,
              enableSuggestions: !field.secret,
              enableIMEPersonalizedLearning: !field.secret,
              inputFormatters: parts.formatters,
              onChanged: field.onChanged,
              onSubmitted: field.onSubmitted,
              autofocus: field.autofocus,
              enabled: field.enabled,
              contextMenuBuilder: MaterialTextMenu.ofField,
            ),
          ),
        ),
        SupportText(
          help: field.help,
          error: field.error,
          padding: const EdgeInsets.fromLTRB(
            FcSpace.x4,
            FcSpace.x1,
            FcSpace.x4,
            0,
          ),
        ),
      ],
    );
  }
}

/// The hint of a field in large text, with lines that end where a reader expects it.
class _TallHint extends StatelessWidget {
  const _TallHint(
    this.text, {
    required this.lines,
    required this.direction,
    required this.enabled,
  });

  final String text;
  final int lines;
  final TextDirection? direction;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final usual = theme.textTheme.bodyLarge!.copyWith(
      color: enabled ? theme.hintColor : theme.disabledColor,
    );
    return LayoutBuilder(
      builder: (context, room) => WholeWords(
        text,
        maxLines: lines,
        textDirection: direction,
        textAlign: startEdge(Directionality.of(context)),
        // An address that ends in the next line looks like two.
        style: styleToFitWords(context, text, usual, room.maxWidth),
        strutStyle: StrutStyle.fromTextStyle(usual, forceStrutHeight: true),
      ),
    );
  }
}

/// The label of a field in large text. Inside of the field it has one line, which
/// also covers the place of the hint.
class _LabelAbove extends StatelessWidget {
  const _LabelAbove(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      FcSpace.x4,
      FcSpace.x2,
      FcSpace.x4,
      FcSpace.x1,
    ),
    // The field says it.
    child: ExcludeSemantics(
      child: WholeWords(
        text,
        style: context.type.callout.copyWith(
          color: context.colors.textSecondary,
        ),
      ),
    ),
  );
}

/// An outline that does not make the label float into its line: the field is
/// filled, so the label stays inside.
class _FilledBorder extends OutlineInputBorder {
  const _FilledBorder({super.borderRadius, super.borderSide});

  @override
  bool get isOutline => false;

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) => super.paint(canvas, rect, textDirection: textDirection);

  @override
  OutlineInputBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => _FilledBorder(
    borderRadius: borderRadius ?? this.borderRadius,
    borderSide: borderSide ?? this.borderSide,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is _FilledBorder
      ? _FilledBorder(
          borderRadius: BorderRadius.lerp(a.borderRadius, borderRadius, t)!,
          borderSide: BorderSide.lerp(a.borderSide, borderSide, t),
        )
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is _FilledBorder ? b.lerpFrom(this, t) : super.lerpTo(b, t);
}

/// The search bar of Material.
class MaterialFcSearchField extends StatelessWidget {
  const MaterialFcSearchField(this.field, this.parts, {super.key});

  final FcSearchField field;
  final FieldParts parts;

  static const _padding = EdgeInsetsDirectional.only(
    start: FcSpace.x4,
    end: FcSpace.x1,
  );
  static const double _symbol = 24;

  static TextStyle _style(BuildContext context) =>
      Theme.of(context).textTheme.bodyLarge!;

  /// Of what is typed. The hint can be smaller, and the page would move.
  static double _lineHeight(BuildContext context) {
    final style = _style(context);
    return MediaQuery.textScalerOf(context).scale(style.fontSize!) *
        style.height!;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => FocusMark(
      isWhole: true,
      shape: const StadiumBorder(),
      gap: MaterialOutline.inside,
      child: SearchBar(
        controller: parts.controller,
        focusNode: parts.focusNode,
        scrollPadding: fieldScrollPadding(context),
        hintText: field.hint,
        // It stays one line high, between its symbols.
        hintStyle: WidgetStatePropertyAll(
          styleToFit(
            context,
            field.hint,
            _style(
              context,
            ).copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            // The library puts the padding around all and around the text again.
            room.maxWidth - _symbol - 2 * _padding.horizontal,
          ),
        ),
        leading: const FcIconView(FcIcon.search, size: _symbol),
        trailing: parts.tools,
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(context.fieldColor),
        padding: const WidgetStatePropertyAll(_padding),
        constraints: BoxConstraints(
          minHeight: math.max(48, _lineHeight(context)),
        ),
        onChanged: field.onChanged,
        onSubmitted: field.onSubmitted,
        autoFocus: field.autofocus,
        textInputAction: TextInputAction.search,
        contextMenuBuilder: MaterialTextMenu.ofField,
      ),
    ),
  );
}

/// A segment of a list whose name moves up when there is text.
class MaterialFieldRow extends StatelessWidget {
  const MaterialFieldRow(this.row, this.parts, {super.key});

  final FcFieldRow row;
  final FieldParts parts;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final around = Directionality.of(context);
    final hintDirection = row.isCode
        ? directionOfCodeHint(row.hint, around)
        : null;
    final hintLines = linesOfHint(
      context,
      isOneLine: row.secret || (row.maxLines ?? row.lines) == 1,
    );
    final invalid = row.error != null;
    final isAbove = hasLargeText(context);
    final height = heightOfField(
      context,
      secret: row.secret,
      lines: row.lines,
      maxLines: row.maxLines,
      keyboardType: row.keyboardType,
    );
    return FcRowSurface(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isAbove) _LabelAbove(row.label),
          Semantics(
            label: isAbove ? row.label : null,
            validationResult: invalid
                ? SemanticsValidationResult.invalid
                : SemanticsValidationResult.none,
            child: TypedDirection(
              text: parts.controller,
              builder: (context, direction) => TextField(
                textDirection:
                    direction ?? (row.isCode ? TextDirection.ltr : null),
                textAlign: row.isCode ? startEdge(around) : TextAlign.start,
                controller: parts.controller,
                focusNode: parts.focusNode,
                scrollPadding: fieldScrollPadding(context),
                decoration: InputDecoration(
                  labelText: isAbove ? null : row.label,
                  floatingLabelBehavior: row.hintCounts
                      ? FloatingLabelBehavior.always
                      : null,
                  alignLabelWithHint: !row.secret && row.lines > 1,
                  hintText: hintLines == null ? row.hint : null,
                  hint: hintLines == null || row.hint == null
                      ? null
                      : _TallHint(
                          row.hint!,
                          lines: hintLines,
                          direction: hintDirection,
                          enabled: row.enabled,
                        ),
                  hintTextDirection: hintDirection,
                  suffixIcon: _tools(parts),
                  floatingLabelStyle: TextStyle(
                    color: invalid ? fc.colors.tone(FcTone.danger).ink : null,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: FcSpace.x4,
                    vertical: FcSpace.x2,
                  ),
                ),
                obscureText: parts.obscured,
                minLines: height.min,
                maxLines: height.max,
                keyboardType: height.keyboardType,
                textInputAction: row.textInputAction,
                textCapitalization: row.textCapitalization,
                autofillHints: row.enabled ? row.autofillHints : null,
                autocorrect: row.autocorrect && !row.secret,
                enableSuggestions: !row.secret,
                enableIMEPersonalizedLearning: !row.secret,
                inputFormatters: parts.formatters,
                onChanged: row.onChanged,
                onSubmitted: row.onSubmitted,
                autofocus: row.autofocus,
                enabled: row.enabled,
                contextMenuBuilder: MaterialTextMenu.ofField,
              ),
            ),
          ),
          SupportText(
            help: null,
            error: row.error,
            padding: const EdgeInsets.fromLTRB(
              FcSpace.x4,
              0,
              FcSpace.x4,
              FcSpace.x3,
            ),
          ),
        ],
      ),
    );
  }
}
