import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart'
    show AppCare, PhoneApp, ScreenPermission, isProtected, questionsOfSystem;
import 'package:flutter/widgets.dart';

import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'choose_app.dart';
import 'may_tool.dart';

/// The part of the form that says which other apps of the phone a routine may
/// use, and to whom it may write there. Nobody can be asked while it runs, so
/// everything is named here, one by one.
class MayApps extends ConsumerStatefulWidget {
  const MayApps({
    required this.agentId,
    required this.may,
    required this.onChanged,
    super.key,
  });

  final String agentId;

  /// Everything that is allowed, of which only [appIn] is of interest here.
  final Set<String> may;
  final ValueChanged<Set<String>> onChanged;

  @override
  ConsumerState<MayApps> createState() => _MayAppsState();
}

class _MayAppsState extends ConsumerState<MayApps> {
  /// What has been here stays when it is switched off, so that no row jumps
  /// away under the finger.
  late final Set<ScreenPermission> _seen = {
    for (final name in widget.may) ?appIn(name),
  };

  Future<({bool isThere, Map<String, PhoneApp> apps})> _load() async {
    final tools = await ref
        .read(thisPhoneProvider)
        .agents
        .tools(widget.agentId);
    final isThere = tools.tools.any(
      (tool) =>
          tool.descriptor.name == ScreenPermission.tool &&
          tool.isEnabled &&
          tool.rule != RuleEffect.ask &&
          tool.rule != RuleEffect.deny,
    );
    if (!isThere && _seen.isEmpty) {
      return (isThere: false, apps: const <String, PhoneApp>{});
    }
    return (isThere: isThere, apps: await appsById(ref.read(phoneProvider)));
  }

  void _set(ScreenPermission permission, {required bool may}) {
    setState(() => _seen.add(permission));
    final next = {...widget.may};
    if (may) {
      next.add(nameOfApp(permission));
      // Nobody writes in an app that is not used.
      if (permission.isToSend) {
        next.add(nameOfApp(ScreenPermission.use(permission.appId)));
      }
    } else {
      next.removeWhere(
        (name) => switch (appIn(name)) {
          final it? =>
            it == permission ||
                !permission.isToSend && it.appId == permission.appId,
          null => false,
        },
      );
    }
    widget.onChanged(next);
  }

  Future<void> _choose(Map<String, PhoneApp> apps) async {
    final chosen = await chooseApp(context, [
      for (final app in apps.values)
        // Nobody opens a question of the system.
        if (!isProtected(app) && app.id != questionsOfSystem.id) app,
    ]);
    if (chosen == null || !mounted) return;
    if (chosen.care case final care? when !await _isAllowed(chosen, care)) {
      return;
    }
    if (!mounted) return;
    _set(ScreenPermission.use(chosen.id), may: true);
  }

  /// Asks about an app that is allowed only with what can happen there.
  Future<bool> _isAllowed(PhoneApp app, AppCare care) {
    final words = context.words;
    return showFcConfirm(
      context,
      title: words.appsCareTitle(app.name),
      message: switch (care) {
        AppCare.rights => words.appsCareRights(app.name),
        AppCare.installs => words.appsCareInstalls(app.name),
        AppCare.secrets => words.appsCareSecrets(app.name),
        AppCare.money => words.appsCareMoney(app.name),
        AppCare.commands => words.appsCareCommands(app.name),
      },
      confirm: words.appsCareAllow,
    );
  }

  Future<void> _name(String appId, String app) async {
    final words = context.words;
    final person = await showFcPrompt(
      context,
      title: words.routinesAppsWhom(app),
      message: words.routinesAppsWhomMore,
      confirm: words.routinesAppsWhomDone,
    );
    final name = person?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (name.isEmpty || !mounted) return;
    _set(ScreenPermission.send(appId, person: name), may: true);
  }

  @override
  Widget build(BuildContext context) => Loaded(
    load: _load,
    about: (
      widget.agentId,
      ref.watch(thisPhoneProvider).settings.all.watch(context).hash,
    ),
    waiting: const SizedBox.shrink(),
    builder: (context, found, _) => found.isThere || _seen.isNotEmpty
        ? _section(context, found.apps)
        : const SizedBox.shrink(),
  );

  Widget _section(BuildContext context, Map<String, PhoneApp> apps) {
    final words = context.words;
    bool isOn(ScreenPermission it) => widget.may.contains(nameOfApp(it));
    return FcSection(
      header: words.routinesApps,
      footer: words.routinesAppsMore,
      children: [
        for (final appId in {for (final it in _seen) it.appId}) ...[
          FcSwitchRow(
            key: ValueKey(appId),
            icon: FcIcon.screen,
            title: apps[appId]?.name ?? appId,
            subtitle: words.routinesAppsUse,
            value: isOn(ScreenPermission.use(appId)),
            onChanged: (may) => _set(ScreenPermission.use(appId), may: may),
          ),
          for (final it in _seen)
            if (it.appId == appId && it.isToSend)
              FcSwitchRow(
                key: ValueKey(it),
                title: words.routinesAppsWrite(
                  it.person ?? '',
                  apps[appId]?.name ?? appId,
                ),
                value: isOn(it),
                onChanged: (may) => _set(it, may: may),
              ),
          if (isOn(ScreenPermission.use(appId)))
            FcButtonRow(
              label: words.routinesAppsAddWhom(apps[appId]?.name ?? appId),
              onPressed: () =>
                  unawaited(_name(appId, apps[appId]?.name ?? appId)),
            ),
        ],
        FcButtonRow(
          label: words.routinesAppsAdd,
          icon: FcIcon.add,
          onPressed: () => unawaited(_choose(apps)),
        ),
      ],
    );
  }
}
