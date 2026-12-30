import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'advanced_editor.dart';
import 'advanced_fields.dart';
import 'advanced_look.dart';
import 'advanced_places.dart';

/// What few people need: the pages about the server and other machines, and the
/// settings that have no page of their own.
class AdvancedPage extends ConsumerStatefulWidget {
  const AdvancedPage({super.key});

  @override
  ConsumerState<AdvancedPage> createState() => _AdvancedPageState();
}

class _AdvancedPageState extends ConsumerState<AdvancedPage> {
  final _search = TextEditingController();

  /// With texts in the language of the app. The English ones until they come.
  List<SettingField> _fields = settingFields;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The texts are others when the language changes.
    context.words;
    unawaited(_translate());
  }

  Future<void> _translate() async {
    try {
      final schema = await ref.read(thisPhoneProvider).settings.schema();
      if (mounted) setState(() => _fields = settingFieldsIn(schema));
    } on Trouble {
      // While the phone does not work, the settings can be read all the same.
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final settings = phone.settings;
    settings.all.watch(context);
    final terms = _search.text.toLowerCase().split(' ')
      ..removeWhere((term) => term.isEmpty);
    final agents = phone.agents.all.watch(context);
    final own = <SettingPlace, List<SettingField>>{};
    final groups = <String, List<SettingField>>{};
    final looks = <SettingField, SettingLook>{};
    final facts = ref.watch(factsProvider);
    for (final field in settingFieldsFor(
      isAndroid: facts.isAndroid,
      fields: _fields,
    )) {
      final look = SettingLook.of(field, words, agents: agents, facts: facts);
      if (!field.matches(terms, '${look.title} ${look.description}')) continue;
      looks[field] = look;
      final group = switch (look.place) {
        final place? => own[place] ??= [],
        null => groups[field.group] ??= [],
      };
      group.add(field);
    }
    final places = [
      for (final place in AdvancedPlace.values)
        if (place.matches(words, terms)) place,
    ];
    final margin = FcWidth.of(context).margin;
    Widget row(SettingField field) =>
        _row(context, field, looks[field]!, settings);
    return FcPage(
      title: words.settingsAdvanced,
      grouped: true,
      search: FcPageSearch(
        controller: _search,
        hint: words.settingsAdvancedSearch,
        onChanged: (_) => setState(() {}),
      ),
      slivers: [
        if (places.isNotEmpty)
          SliverToBoxAdapter(child: AdvancedPlaces(places)),
        for (final MapEntry(key: place, value: fields) in own.entries)
          FcSliverSection(
            header: switch (place) {
              SettingPlace.agents => words.appAgents,
              SettingPlace.phone => words.appThisPhone,
            },
            itemCount: fields.length,
            itemBuilder: (context, index) => row(fields[index]),
          ),
        if (terms.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(margin, FcSpace.x6, margin, 0),
              child: WholeWords(
                words.settingsAdvancedNote,
                style: context.type.footnote.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ),
          ),
        if (looks.isEmpty && places.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: FcEmpty(
                icon: FcIcon.search,
                title: words.settingsAdvancedNone,
                text: words.settingsAdvancedNoneText,
              ),
            ),
          ),
        for (final MapEntry(key: group, value: fields) in groups.entries)
          FcSliverSection(
            header: group,
            footer: fields.any((field) => field.path.startsWith('gateway.'))
                ? _listening(context, phone.connections.status.watch(context))
                : null,
            itemCount: fields.length,
            itemBuilder: (context, index) => row(fields[index]),
          ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }

  /// What the gateway does with the settings of its ports.
  String? _listening(BuildContext context, GatewayStatus status) {
    final words = context.words;
    final ports = [
      for (final port in status.ports)
        if (port.isListening) port.port,
    ];
    final lines = [
      if (ports.isNotEmpty)
        words.settingsAdvancedListening(
          words.row([for (final port in ports) '$port']),
        ),
      for (final port in status.ports)
        if (port.problem case final problem?)
          words.settingsAdvancedPortProblem('${port.port}', problem),
    ];
    return lines.isEmpty ? null : lines.join('\n');
  }

  Widget _row(
    BuildContext context,
    SettingField field,
    SettingLook look,
    PhoneSettings settings,
  ) {
    final words = context.words;
    final value = field.valueIn(settings);
    final isChanged = field.isChangedIn(settings);
    // The key says nothing to those for whom the other words are.
    final key = look.place == null ? field.path : null;
    final note = switch (key) {
      final key? when isChanged => words.settingsAdvancedChanged(key),
      null when isChanged => words.settingsAdvancedChangedOnly,
      _ => key,
    };
    if (field.kind == SettingKind.flag) {
      return FcSwitchRow(
        key: ValueKey(field.path),
        title: look.title,
        subtitle: [look.description, ?note].join('\n'),
        value: value == true,
        // Back at the default, it follows the default from then on.
        onChanged: (on) => unawaited(
          changeSetting(
            context,
            settings,
            field,
            on == field.defaultValue ? null : on,
          ),
        ),
      );
    }
    return FcRow(
      key: ValueKey(field.path),
      title: look.title,
      subtitle: note,
      subtitleTone: isChanged ? FcTone.info : null,
      value: look.valueText(words, value),
      menu: [
        if (isChanged)
          FcAction(
            label: words.settingsAdvancedReset,
            icon: FcIcon.undo,
            onSelected: () =>
                unawaited(changeSetting(context, settings, field, null)),
          ),
      ],
      onTap: () => look.page == null
          ? unawaited(
              showSettingSheet(
                context,
                field: field,
                look: look,
                settings: settings,
              ),
            )
          : context.open(look.page!),
    );
  }
}
