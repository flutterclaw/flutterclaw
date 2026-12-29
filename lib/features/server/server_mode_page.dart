import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter/widgets.dart';

import '../../app/parts/timely.dart';
import '../../app/services/app_lock.dart' show Door;
import '../../app/services/app_services.dart';
import '../../app/services/outside.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/preferences.dart' show Preference;
import 'parts/server_mode_face.dart';
import 'parts/server_mode_setup.dart';

/// A phone that is left somewhere with this app in front: the screen stays on,
/// almost black, with what one wants to know in passing.
///
/// On iOS it is the only way for the agents to answer all the time. Android does
/// that without any page, and has this one for a phone that stands on a desk.
///
/// The screen stays on only on a charger, unless the owner says otherwise,
/// because it would empty the battery in a few hours.
class ServerModePage extends ConsumerStatefulWidget {
  const ServerModePage({super.key});

  /// How long the screen is as bright as the user has it, after the page opened
  /// or was touched.
  static const Duration litFor = Duration(seconds: 20);

  /// Whether the screen also stays on without a charger.
  static const String onBatterySetting = 'server.on_battery';

  @override
  ConsumerState<ServerModePage> createState() => _ServerModePageState();
}

class _ServerModePageState extends ConsumerState<ServerModePage> {
  /// Kept, because it is needed when the page is gone.
  late final Outside _outside = ref.read(outsideProvider);
  late final Preference<bool> _onBattery = ref
      .read(preferencesProvider)
      .flag(ServerModePage.onBatterySetting, or: false);

  /// Runs while the screen is not yet dim.
  Timer? _lit;

  /// What the phone was told last. Null when it has to be told again.
  bool? _isAwake;
  bool? _isDim;
  bool _wasCurrent = true;

  /// Somebody who comes back to the app gets to see the page.
  late final AppLifecycleListener _life = AppLifecycleListener(
    onResume: _light,
  );

  @override
  void initState() {
    super.initState();
    _life;
    _startLight();
  }

  void _startLight() {
    _lit?.cancel();
    _lit = Timer(ServerModePage.litFor, () => setState(() => _lit = null));
  }

  void _light() => setState(_startLight);

  void _apply({required bool isAwake, required bool isDim}) {
    if (isAwake != _isAwake) {
      unawaited(_outside.keepScreenOn(isOn: _isAwake = isAwake));
    }
    if (isDim != _isDim) {
      unawaited(_outside.dimScreen(isOn: _isDim = isDim));
    }
  }

  Future<void> _setUp() async {
    await showServerModeSetup(context);
    if (mounted) _light();
  }

  @override
  void dispose() {
    _life.dispose();
    _lit?.cancel();
    _apply(isAwake: false, isDim: false);
    super.dispose();
  }

  /// Of the pixels themselves, which are off then.
  static const Color _black = Color(0xFF000000);

  /// Until the clock shows another time.
  Duration _untilNextMinute() {
    final now = ref.read(nowProvider)();
    return Duration(seconds: 60 - now.second, milliseconds: 100);
  }

  @override
  Widget build(BuildContext context) {
    final condition = ref.watch(serverWatchProvider).condition.watch(context);
    final onBattery = _onBattery.watch(context);
    final stays = condition.isCharging || onBattery;
    // Another page may lie over this one, such as a sheet or a chat that a
    // notification opened. It is read like any other.
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    // And it may have let the screen go.
    if (isCurrent && !_wasCurrent) _isAwake = null;
    _wasCurrent = isCurrent;
    // The door of the lock lies over the page, and is to be read.
    final isLocked =
        ref.watch(lockProvider).state.watch(context).door != Door.open;
    _apply(
      isAwake: stays,
      isDim: stays && isCurrent && !isLocked && _lit == null,
    );

    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: FcTheme(
        data: context.fc.copyWith(
          colors: context.fc.isApple
              ? FcColors.ios(brightness: Brightness.dark)
              : FcColors.material(fcBrandScheme(Brightness.dark)),
        ),
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => _light(),
          child: ColoredBox(
            color: _black,
            child: Timely(
              staleAfter: _untilNextMinute,
              builder: (context) => ServerModeFace(
                condition: condition,
                staysOnBattery: onBattery,
                onStayOnBattery: (stays) {
                  _onBattery.value = stays;
                  _light();
                },
                onSetUp: () => unawaited(_setUp()),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
