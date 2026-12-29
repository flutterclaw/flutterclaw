import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/timely.dart';
import '../../app/services/app_services.dart';
import '../../app/services/outside.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'background.dart';

/// Keeps an iPhone on a charger awake with this app in front, which is the only
/// way iOS lets its agents answer all the time.
///
/// Black, because that needs the least power, and with everything at another
/// place every minute, so that nothing burns into the screen.
class ServerModePage extends ConsumerStatefulWidget {
  const ServerModePage({super.key});

  @override
  ConsumerState<ServerModePage> createState() => _ServerModePageState();
}

class _ServerModePageState extends ConsumerState<ServerModePage> {
  /// Kept, because it is needed when the page is gone.
  late final Outside _outside = ref.read(outsideProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_outside.keepScreenOn(isOn: true));
  }

  @override
  void dispose() {
    unawaited(_outside.keepScreenOn(isOn: false));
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
  Widget build(BuildContext context) => AnnotatedRegion(
    value: SystemUiOverlayStyle.light,
    child: FcTheme(
      data: context.fc.copyWith(
        colors: context.fc.isApple
            ? FcColors.ios(brightness: Brightness.dark)
            : FcColors.material(fcBrandScheme(Brightness.dark)),
      ),
      child: ColoredBox(
        color: _black,
        child: Timely(
          staleAfter: _untilNextMinute,
          builder: (context) => WithBackground(
            builder: (context, background) =>
                _Face(background, minute: ref.read(nowProvider)().minute),
          ),
        ),
      ),
    ),
  );
}

class _Face extends ConsumerWidget {
  const _Face(this.background, {required this.minute});

  final Background background;
  final int minute;

  /// A walk through the page in small steps, which comes back after an hour.
  Alignment get _place {
    double swing(int steps) {
      final at = minute % (steps * 2);
      return (at < steps ? at : steps * 2 - at) / steps * 2 - 1;
    }

    return Alignment(swing(6), swing(15) * 0.8);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final type = context.type;
    final colors = context.colors;
    final phone = ref.watch(thisPhoneProvider);
    final isReady = phone.state.watch(context) is PhoneReady;
    final names = [
      for (final channel in phone.channels.all.watch(context))
        if (channel.state == 'connected') channel.name,
    ];
    final isCharging =
        background.readings == null ||
        background.readings!.isCharging ||
        background.readings!.isFull;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, size) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: size.maxHeight),
            child: Align(
              alignment: _place,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Padding(
                  padding: const EdgeInsets.all(FcSpace.x5),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: FcSpace.x3,
                    children: [
                      WholeWords(
                        When.of(context).time(ref.read(nowProvider)()),
                        textAlign: TextAlign.center,
                        style: type.hero.copyWith(color: colors.textSecondary),
                      ),
                      FcStatus(
                        tone: isReady ? FcTone.success : FcTone.danger,
                        label: isReady
                            ? words.serverModeOn
                            : words.serverModeWait,
                        textAlign: TextAlign.center,
                      ),
                      if (!isCharging)
                        FcStatus(
                          tone: FcTone.needsYou,
                          label: words.serverModeCharge,
                          textAlign: TextAlign.center,
                        ),
                      WholeWords(
                        names.isEmpty
                            ? words.serverModeNoLinks
                            : words.serverModeLinks(words.row(names)),
                        textAlign: TextAlign.center,
                        style: type.callout.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                      WholeWords(
                        words.serverModeHow,
                        textAlign: TextAlign.center,
                        style: type.footnote.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                      FcButton(
                        label: words.serverModeEnd,
                        kind: FcButtonKind.plain,
                        onPressed: () => context.leave(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
