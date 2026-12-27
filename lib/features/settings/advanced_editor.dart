import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../local/this_phone.dart' show PhoneSettings;
import '../../words/words.dart';
import 'advanced_fields.dart';
import 'advanced_look.dart';

/// Saves [value], or the standard for null. What opens the phone or lets agents
/// act unasked is said first.
Future<bool> changeSetting(
  BuildContext context,
  PhoneSettings settings,
  SettingField field,
  Object? value,
) async {
  final words = context.words;
  final warning = switch ((field.path, value)) {
    ('gateway.lan', true) => (
      words.settingsAdvancedLanTitle,
      words.settingsAdvancedLanText,
      words.settingsAdvancedLanConfirm,
    ),
    ('approvals.mode', 'off') => (
      words.settingsAdvancedNoAskTitle,
      words.settingsAdvancedNoAskText,
      words.settingsAdvancedNoAskConfirm,
    ),
    _ => null,
  };
  if (warning case (final title, final message, final confirm)) {
    final sure = await showFcConfirm(
      context,
      title: title,
      message: message,
      confirm: confirm,
      destructive: true,
    );
    if (!sure || !context.mounted) return false;
  }
  return attempt(context, () => settings.set(field.path, value));
}

/// The sheet in which one setting is changed or reset.
Future<void> showSettingSheet(
  BuildContext context, {
  required SettingField field,
  required SettingLook look,
  required PhoneSettings settings,
}) => showFcSheet<void>(
  context,
  title: look.title,
  initial: 0.7,
  builder: (context) => _Editor(field: field, look: look, settings: settings),
);

class _Editor extends StatefulWidget {
  const _Editor({
    required this.field,
    required this.look,
    required this.settings,
  });

  final SettingField field;
  final SettingLook look;
  final PhoneSettings settings;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> with Acting {
  late final TextEditingController _text = TextEditingController(
    text: switch (widget.field.valueIn(widget.settings)) {
      _ when widget.field.kind == SettingKind.map => widget.field.jsonIn(
        widget.settings,
      ),
      null => '',
      final List<Object?> items => items.join('\n'),
      final other => '$other',
    },
  );
  String? _error;

  SettingField get _field => widget.field;
  SettingLook get _look => widget.look;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _set(Object? value) async {
    var done = false;
    await act(
      () async =>
          done = await changeSetting(context, widget.settings, _field, value),
    );
    if (done && mounted) Navigator.pop(context);
  }

  void _save() {
    final words = context.words;
    final (:value, :problem, :detail) = _field.parse(_text.text);
    final error = switch (problem) {
      null => null,
      SettingProblem.notANumber => words.settingsAdvancedNotANumber,
      SettingProblem.tooSmall => words.settingsAdvancedTooSmall(
        '${_field.minimum}',
      ),
      SettingProblem.tooLarge => words.settingsAdvancedTooLarge(
        '${_field.maximum}',
      ),
      SettingProblem.wrongForm => switch ((_look.example, detail)) {
        (final example?, _) => words.settingsAdvancedLooksLike(example),
        (_, final hint?) => words.settingsAdvancedWrongForm(hint),
        _ => words.settingsAdvancedWrongFormPlain,
      },
      SettingProblem.notJson => words.settingsAdvancedNotJson,
    };
    setState(() => _error = error);
    if (error == null) unawaited(_set(value));
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final value = _field.valueIn(widget.settings);
    final quiet = context.type.footnote.copyWith(
      color: context.colors.textSecondary,
    );
    final margin = FcWidth.of(context).margin;
    Widget padded(Widget child) => Padding(
      padding: EdgeInsets.symmetric(horizontal: margin),
      child: child,
    );
    final isChoice = _look.options.isNotEmpty;
    final (fewest, most) = switch (_field.kind) {
      SettingKind.map => (6, 14),
      SettingKind.list => (3, 6),
      _ => (1, 1),
    };
    final isTyped = _field.kind != SettingKind.flag && !isChoice;
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        top: FcSpace.x2,
        bottom: FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x4,
        children: [
          if (_look.description.isNotEmpty)
            padded(Text(_look.description, style: context.type.callout)),
          padded(
            Text(
              _field.path,
              style: context.type.code.copyWith(
                color: context.colors.textSecondary,
              ),
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.start,
            ),
          ),
          if (_field.kind == SettingKind.flag)
            FcSection(
              margin: EdgeInsets.symmetric(horizontal: margin),
              children: [
                FcSwitchRow(
                  title: _look.title,
                  value: value == true,
                  busy: isBusy(),
                  onChanged: (on) => unawaited(_set(on)),
                ),
              ],
            )
          else if (isChoice)
            FcSection(
              margin: EdgeInsets.symmetric(horizontal: margin),
              children: [
                for (final option in _look.options)
                  FcCheckRow.single(
                    title: option.title,
                    subtitle: option.subtitle,
                    selected: option.value == value,
                    onTap: isBusy()
                        ? null
                        : () => unawaited(_set(option.value)),
                  ),
              ],
            )
          else
            padded(
              FcTextField(
                controller: _text,
                label: _look.title,
                hint: _look.example,
                help: switch (_field.kind) {
                  SettingKind.list => words.settingsAdvancedListHint,
                  SettingKind.map => words.settingsAdvancedMapHint,
                  _ => null,
                },
                error: _error,
                lines: fewest,
                maxLines: most,
                autocorrect: false,
                keyboardType: switch (_field.kind) {
                  SettingKind.integer => TextInputType.number,
                  SettingKind.number => const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  SettingKind.list ||
                  SettingKind.map => TextInputType.multiline,
                  _ => TextInputType.text,
                },
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
              ),
            ),
          // The choices show it, or it is the switch turned around.
          if (_field.defaultValue != null &&
              _look.place == null &&
              _field.kind != SettingKind.map)
            padded(
              Text(
                words.settingsAdvancedDefault(
                  _look.valueText(words, _field.defaultValue),
                ),
                style: quiet,
              ),
            ),
          if (isTyped)
            padded(
              FcButton(
                label: words.settingsAdvancedSave,
                size: FcButtonSize.large,
                expand: true,
                busy: isBusy(),
                onPressed: _save,
              ),
            ),
          if (_field.isChangedIn(widget.settings))
            padded(
              FcButton(
                label: words.settingsAdvancedReset,
                kind: FcButtonKind.plain,
                expand: true,
                onPressed: () => unawaited(_set(null)),
              ),
            ),
        ],
      ),
    );
  }
}
