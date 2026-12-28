import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/abilities.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'lending_model.dart';

/// Lets the user decide what one agent may do with one ability.
Future<void> showAbilitySheet(
  BuildContext context, {
  required Borrower borrower,
  required MachineKind kind,
  required PhoneAbility ability,
  required String who,
}) => showFcSheet<void>(
  context,
  title: context.words.ability(ability),
  initial: 0.7,
  builder: (context) =>
      _AbilitySheet(borrower: borrower, kind: kind, ability: ability, who: who),
);

class _AbilitySheet extends ConsumerStatefulWidget {
  const _AbilitySheet({
    required this.borrower,
    required this.kind,
    required this.ability,
    required this.who,
  });

  final Borrower borrower;
  final MachineKind kind;
  final PhoneAbility ability;
  final String who;

  @override
  ConsumerState<_AbilitySheet> createState() => _AbilitySheetState();
}

class _AbilitySheetState extends ConsumerState<_AbilitySheet> with Acting {
  PhoneAbility get _ability => widget.ability;
  MachineKind get _kind => widget.kind;

  LendingBook get _book => ref.read(lendingProvider).book;

  Future<bool> _allowSystem() async {
    final words = context.words;
    final phone = ref.read(phoneProvider);
    final sure = await showFcConfirm(
      context,
      title: words.lendingAllowTitle(words.ability(_ability)),
      message: words.lendingAllowText(
        ref.read(factsProvider).isAndroid ? 'Android' : 'iOS',
      ),
      confirm: words.lendingContinue,
    );
    if (!sure || !mounted) return false;
    await attempt(context, () => phone.request(_ability));
    return true;
  }

  Future<void> _choose(Access next, {required bool isChange}) async {
    final words = context.words;
    final book = _book;
    final access = book.rulesOf(widget.borrower)[_ability];
    final steps = stepsTo(
      next,
      current: isChange ? access.change : access.look,
      ability: _ability,
      permission: ref.read(phoneProvider).permission(_ability),
    );
    if (steps.warns) {
      final sure = await showFcConfirm(
        context,
        title: words.lendingOnTitle(words.ability(_ability)),
        message: _ability == PhoneAbility.shell
            ? words.lendingOnShellText(widget.who)
            : words.lendingOnScreenText(widget.who),
        confirm: words.lendingOnConfirm,
        destructive: true,
      );
      if (!sure || !mounted) return;
    }
    if (steps.asksSystem && !await _allowSystem()) return;
    if (!mounted) return;
    FcHaptics.selection();
    // Read again: the card of a request may have changed them meanwhile.
    final rules = book.rulesOf(widget.borrower);
    await act(
      () => book.setRules(
        widget.borrower,
        rules.withAccess(
          _ability,
          _kind.choose(
            next,
            now: rules[_ability],
            ability: _ability,
            isChange: isChange,
          ),
        ),
      ),
    );
  }

  Future<void> _setScope(LendingScope Function(LendingScope) change) {
    final rules = _book.rulesOf(widget.borrower);
    return act(
      () =>
          _book.setRules(widget.borrower, rules.withScope(change(rules.scope))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = ref.watch(phoneProvider);
    final book = ref.watch(lendingProvider).book;
    return StreamBuilder(
      stream: phone.changes,
      builder: (context, _) => StreamBuilder(
        stream: book.changes,
        builder: (context, _) => _content(context, phone, book),
      ),
    );
  }

  Widget _content(BuildContext context, Phone phone, LendingBook book) {
    final words = context.words;
    final rules = book.rulesOf(widget.borrower);
    final access = rules[_ability];
    final permission = phone.permission(_ability);
    final margin = FcWidth.of(context).margin;
    final both = _kind.canLook(_ability) && _kind.canChange(_ability);
    Widget padded(Widget child) => Padding(
      padding: EdgeInsets.symmetric(horizontal: margin),
      child: child,
    );
    Widget choice(String label, Access value, {required bool isChange}) =>
        padded(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x2,
            children: [
              Semantics(
                header: true,
                child: WholeWords(label, style: context.type.headline),
              ),
              FcChoice<Access>(
                label: label,
                options: {
                  for (final option in Access.values)
                    option: words.access(option),
                },
                value: value,
                onChanged: (next) =>
                    unawaited(_choose(next, isChange: isChange)),
              ),
              WholeWords(
                switch (value) {
                  Access.off => words.lendingAccessOffText,
                  Access.ask => words.lendingAccessAskText,
                  Access.on => words.lendingAccessOnText,
                },
                style: context.type.footnote.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          ),
        );
    final isOff = _kind.isOffFor(_ability, access);
    final isBlocked =
        !isOff &&
        (permission == PermissionState.denied ||
            permission == PermissionState.notAsked);
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        top: FcSpace.x2,
        bottom: FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x5,
        children: [
          padded(
            WholeWords(
              words.aboutAbility(_ability),
              style: context.type.callout.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),
          if (isBlocked)
            padded(
              FcBanner(
                tone: FcTone.needsYou,
                text: words.lendingSystemBlocks,
                action: permission == PermissionState.denied
                    ? words.lendSettings
                    : words.lendingSystemAllow,
                onAction: permission == PermissionState.denied
                    ? () => unawaited(
                        attempt(
                          context,
                          ref.read(outsideProvider).openSystemSettings,
                        ),
                      )
                    : () => unawaited(_allowSystem()),
              ),
            ),
          if (both) ...[
            choice(words.lendingLook, access.look, isChange: false),
            choice(words.lendingChange, access.change, isChange: true),
          ] else if (_ability == PhoneAbility.shell)
            choice(words.lendingRunShell, access.change, isChange: true)
          else
            choice(
              words.lendingUse,
              _kind.canLook(_ability) ? access.look : access.change,
              isChange: !_kind.canLook(_ability),
            ),
          if (!isOff) ..._scope(context, phone, rules.scope, margin),
        ],
      ),
    );
  }

  /// Which part of the personal data is meant.
  List<Widget> _scope(
    BuildContext context,
    Phone phone,
    LendingScope scope,
    double margin,
  ) {
    final words = context.words;
    final padding = EdgeInsets.symmetric(horizontal: margin);
    switch (_ability) {
      case PhoneAbility.location:
        return [
          FcSection(
            margin: padding,
            footer: words.lendingPreciseNote,
            children: [
              FcSwitchRow(
                title: words.lendingPrecise,
                value: scope.isPlacePrecise,
                onChanged: (on) =>
                    unawaited(_setScope((scope) => scope.withPrecisePlace(on))),
              ),
            ],
          ),
        ];
      case PhoneAbility.contacts:
        // OpenClaw knows nothing else about a person.
        final fields = _kind == MachineKind.openClaw
            ? const [ContactField.phone, ContactField.email]
            : ContactField.values;
        return [
          FcSection(
            margin: padding,
            header: words.lendingContactsHeader,
            footer: words.lendingContactsNote,
            children: [
              for (final field in fields)
                FcCheckRow.multiple(
                  title: words.lendingContactField(field.name),
                  selected: scope.contactFields.contains(field),
                  onTap: () => unawaited(
                    _setScope(
                      (scope) => scope.withContactField(
                        field,
                        !scope.contactFields.contains(field),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ];
      case PhoneAbility.calendar:
        final permission = phone.permission(_ability);
        if (permission != PermissionState.granted &&
            permission != PermissionState.limited) {
          return const [];
        }
        return [
          _Calendars(
            phone: phone,
            chosen: scope.calendarIds,
            margin: padding,
            onChosen: (ids) =>
                unawaited(_setScope((scope) => scope.withCalendars(ids))),
          ),
        ];
      case PhoneAbility.health:
        final metrics = phone.health.readable.toList()
          ..sort((a, b) => a.index.compareTo(b.index));
        return [
          FcSection(
            margin: padding,
            header: words.lendingHealthHeader,
            footer: scope.healthMetrics.isEmpty
                ? words.lendingHealthNone
                : null,
            children: [
              for (final metric in metrics)
                FcCheckRow.multiple(
                  title: words.lendingMetric(metric.wireName),
                  selected: scope.healthMetrics.contains(metric),
                  onTap: () => unawaited(
                    _setScope(
                      (scope) => scope.withMetric(
                        metric,
                        !scope.healthMetrics.contains(metric),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ];
      case _:
        return const [];
    }
  }
}

/// All calendars, or the ones chosen.
class _Calendars extends StatelessWidget {
  const _Calendars({
    required this.phone,
    required this.chosen,
    required this.margin,
    required this.onChosen,
  });

  final Phone phone;

  /// Null stands for all, also those added later.
  final Set<String>? chosen;
  final EdgeInsetsGeometry margin;
  final ValueChanged<Set<String>?> onChosen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Loaded<List<PhoneCalendar>>(
      load: phone.calendars.list,
      builder: (context, calendars, _) => FcSection(
        margin: margin,
        header: words.lendingCalendars,
        children: [
          FcCheckRow.multiple(
            title: words.lendingAllCalendars,
            selected: chosen == null,
            onTap: () => onChosen(chosen == null ? const {} : null),
          ),
          for (final calendar in calendars)
            FcCheckRow.multiple(
              title: calendar.title,
              subtitle: calendar.account,
              selected: chosen?.contains(calendar.id) ?? true,
              onTap: () {
                final ids = chosen ?? {for (final c in calendars) c.id};
                final next = ids.contains(calendar.id)
                    ? ({...ids}..remove(calendar.id))
                    : {...ids, calendar.id};
                onChosen(
                  calendars.every((c) => next.contains(c.id)) ? null : next,
                );
              },
            ),
        ],
      ),
    );
  }
}
