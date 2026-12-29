import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/code_to_scan.dart';
import '../../app/parts/guide_step.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'channel_refusal.dart';

/// Shows what WhatsApp has to see, until it has confirmed the link.
class WhatsAppLink extends ConsumerStatefulWidget {
  const WhatsAppLink({
    required this.channel,
    required this.request,
    required this.settings,
    required this.onLinked,
    required this.onBack,
    required this.onOther,
    super.key,
  });

  final ChannelView channel;

  /// A code to type or a picture to scan. Another one starts a new attempt.
  final LinkRequest request;

  /// What the user has chosen before.
  final Map<String, Object?> settings;
  final VoidCallback onLinked;
  final VoidCallback onBack;

  /// Goes on in the other way, where that is possible.
  final VoidCallback? onOther;

  @override
  ConsumerState<WhatsAppLink> createState() => _WhatsAppLinkState();
}

class _WhatsAppLinkState extends ConsumerState<WhatsAppLink> {
  StreamSubscription<ChannelLinkStep>? _attempt;
  ChannelLinkStep? _step;
  Trouble? _trouble;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(WhatsAppLink oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request) _start();
  }

  @override
  void dispose() {
    unawaited(_attempt?.cancel());
    super.dispose();
  }

  void _start() {
    unawaited(_attempt?.cancel());
    _step = null;
    _trouble = null;
    _attempt = ref
        .read(thisPhoneProvider)
        .channels
        .link(widget.channel.id, widget.request, settings: widget.settings)
        .listen(
          _onStep,
          onError: (Object error, StackTrace trace) {
            FcHaptics.failed();
            setState(() {
              _step = null;
              _trouble = troubleOf(error, trace);
            });
          },
          cancelOnError: true,
        );
  }

  void _onStep(ChannelLinkStep step) {
    if (step is ChannelLinked) {
      FcHaptics.finished();
      return widget.onLinked();
    }
    setState(() => _step = step);
  }

  Future<void> _copyAndOpen(String code) => attempt(context, () async {
    final outside = ref.read(outsideProvider);
    await outside.copySecret(code);
    // Not every version answers to every address.
    for (final address in const ['whatsapp://app', 'whatsapp://send']) {
      if (await outside.open(Uri.parse(address))) return;
    }
    if (mounted) showFcNotice(context, context.words.channelsWhatsappMissing);
  });

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final channel = widget.channel;
    final isCode = widget.request is LinkByCode;
    final trouble = _trouble;
    final step = _step;
    return FcPage(
      title: channel.name,
      grouped: true,
      leading: FcBarItem(
        id: 'cancel',
        label: words.appCancel,
        icon: FcIcon.close,
        showLabel: context.fc.isApple,
        onPressed: widget.onBack,
      ),
      bottom: switch (step) {
        _ when trouble != null => BottomAction(
          trouble: words.channelTrouble(trouble, channel),
          child: FcButton(
            label: words.channelsWhatsappNewCode,
            size: FcButtonSize.large,
            expand: true,
            onPressed: () => setState(_start),
          ),
        ),
        ShowLinkCode(:final code) => BottomAction(
          child: FcButton(
            label: words.channelsWhatsappCopy,
            size: FcButtonSize.large,
            expand: true,
            onPressed: () => unawaited(_copyAndOpen(code)),
          ),
        ),
        _ => null,
      },
      slivers: [
        SliverToBoxAdapter(
          child: StepHeader(
            name: channel.name,
            art: _Shown(step, isOver: trouble != null),
            title: switch (step) {
              _ when trouble != null => words.channelsConnectTitle(
                channel.name,
              ),
              LinkConfirming() => words.channelsWhatsappConfirming,
              null => words.channelsWhatsappAsking,
              _ when isCode => words.channelsWhatsappCode,
              _ => words.channelsWhatsappScan,
            },
            text: step is ShowLinkQr ? words.channelsWhatsappScanText : null,
          ),
        ),
        if (step is ShowLinkCode || step is ShowLinkQr) ...[
          SliverToBoxAdapter(child: _Waiting(words.channelsWhatsappWaiting)),
          for (final (index, (title, text)) in [
            (
              words.channelsWhatsappOpenDevices,
              words.channelsWhatsappOpenDevicesText,
            ),
            if (isCode) ...[
              (
                words.channelsWhatsappByNumber,
                words.channelsWhatsappByNumberText,
              ),
              (words.channelsWhatsappPaste, words.channelsWhatsappPasteText),
            ] else
              (
                words.channelsWhatsappByCamera,
                words.channelsWhatsappByCameraText,
              ),
          ].indexed)
            SliverToBoxAdapter(
              child: GuideStep(number: index + 1, title: title, text: text),
            ),
        ],
        if (step is! LinkConfirming && widget.onOther != null)
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                FcRow(
                  icon: isCode ? FcIcon.scan : FcIcon.phone,
                  title: isCode
                      ? words.channelsWhatsappUseQr
                      : words.channelsWhatsappUseCode,
                  subtitle: isCode
                      ? words.channelsWhatsappUseQrText
                      : words.channelsWhatsappUseCodeText,
                  onTap: widget.onOther,
                ),
              ],
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: FcWidth.of(context).margin),
        ),
      ],
    );
  }
}

/// The code, the picture, or that something is on its way.
class _Shown extends StatelessWidget {
  const _Shown(this.step, {required this.isOver});

  final ChannelLinkStep? step;
  final bool isOver;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    final type = context.type;
    return switch (step) {
      ShowLinkCode(:final code) => Semantics(
        liveRegion: true,
        // Read as letters, not as a word.
        label: words.channelsWhatsappCodeLabel(code.split('').join(' ')),
        excludeSemantics: true,
        child: FcCard(
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: WholeWords(
                code.length == 8
                    ? '${code.substring(0, 4)}-${code.substring(4)}'
                    : code,
                textDirection: TextDirection.ltr,
                style: type.title.copyWith(
                  fontFamily: type.code.fontFamily,
                  fontFamilyFallback: type.code.fontFamilyFallback,
                  color: colors.text,
                ),
              ),
            ),
          ),
        ),
      ),
      ShowLinkQr(:final text) => CodeToScan(
        text,
        label: words.channelsWhatsappScanLabel,
        size: 240,
      ),
      _ when isOver => FcIconView(
        FcIcon.warning,
        size: FcSpace.x12,
        color: colors.textSecondary,
      ),
      _ => FcSpinner(size: FcSpace.x8, label: words.channelsWhatsappWaiting),
    };
  }
}

/// Below a code that waits to be used.
class _Waiting extends StatelessWidget {
  const _Waiting(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      FcWidth.of(context).margin,
      FcSpace.x4,
      FcWidth.of(context).margin,
      0,
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const FcSpinner(),
        const SizedBox(width: FcSpace.x2),
        Flexible(
          child: WholeWords(
            text,
            style: context.type.callout.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );
}
