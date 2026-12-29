import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/guide_step.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'background_note.dart';
import 'channel_logic.dart';
import 'channel_options.dart';
import 'channel_words.dart';
import 'whatsapp_link.dart';

/// Links this phone to WhatsApp: whose number it is, what the risk is, and then
/// a code or a picture that WhatsApp has to see.
class WhatsAppGuide extends ConsumerStatefulWidget {
  const WhatsAppGuide({
    required this.channel,
    required this.onLinked,
    this.onCancel,
    super.key,
  });

  final ChannelView channel;
  final VoidCallback onLinked;

  /// Set when it was linked before.
  final VoidCallback? onCancel;

  @override
  ConsumerState<WhatsAppGuide> createState() => _WhatsAppGuideState();
}

class _WhatsAppGuideState extends ConsumerState<WhatsAppGuide> {
  final _number = TextEditingController();
  bool _isOwn = true;
  bool _hasChosen = false;

  /// How WhatsApp is asked, once the user has got that far.
  LinkRequest? _request;

  @override
  void initState() {
    super.initState();
    _number.addListener(() => setState(() {}));
    unawaited(_load());
  }

  /// Whoever links again wants the same as before.
  Future<void> _load() async {
    final Map<String, Object?> settings;
    try {
      settings = await ref
          .read(thisPhoneProvider)
          .channels
          .settingsOf(widget.channel.id);
    } on Exception {
      // Nothing is known about it then, as at the first time.
      return;
    }
    if (!mounted) return;
    setState(() {
      if (!_hasChosen) _isOwn = isOwnNumber(settings);
      final account = '${settings['account'] ?? ''}';
      if (account.isNotEmpty && _number.text.isEmpty) {
        _number.text = '+$account';
      }
    });
  }

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  bool get _isReady =>
      RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(bareNumber(_number.text));

  void _choose({required bool isOwn}) => setState(() {
    _hasChosen = true;
    _isOwn = isOwn;
  });

  void _getCode() {
    if (!_isReady) return;
    FocusScope.of(context).unfocus();
    setState(() => _request = LinkByCode(bareNumber(_number.text)));
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    if (request != null) {
      return WhatsAppLink(
        channel: widget.channel,
        request: request,
        settings: {'mode': _isOwn ? 'self' : 'number'},
        onLinked: widget.onLinked,
        onBack: () => setState(() => _request = null),
        onOther: switch (request) {
          LinkByCode() => () => setState(() => _request = const LinkByQr()),
          // Without a number there is nothing to get a code for.
          LinkByQr() => _isReady ? _getCode : null,
        },
      );
    }
    final words = context.words;
    final channel = widget.channel;
    final cancel = widget.onCancel;
    return FcPage(
      title: channel.name,
      grouped: true,
      leading: cancel == null
          ? null
          : FcBarItem(
              id: 'cancel',
              label: words.appCancel,
              icon: FcIcon.close,
              showLabel: context.fc.isApple,
              onPressed: cancel,
            ),
      bottom: BottomAction(
        child: FcButton(
          label: words.channelsWhatsappGetCode,
          size: FcButtonSize.large,
          expand: true,
          onPressed: _isReady ? _getCode : null,
        ),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: StepHeader(
            name: channel.name,
            art: Mark.channel(
              channel.id,
              name: channel.name,
              size: FcSpace.x12 + FcSpace.x6,
            ),
            title: words.channelsConnectTitle(channel.name),
            text: words.channelsGuideWhatsapp,
          ),
        ),
        SliverToBoxAdapter(
          child: GuideStep(
            number: 1,
            title: words.channelsWhatsappWhose,
            children: whoseNumber(
              words,
              isOwn: _isOwn,
              onChange: (isOwn) => _choose(isOwn: isOwn),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: GuideStep(
            number: 2,
            title: words.channelsWhatsappRisk,
            text: words.channelsWhatsappRiskText,
          ),
        ),
        SliverToBoxAdapter(
          child: GuideStep(
            number: 3,
            title: words.channelsWhatsappPhone,
            text: words.channelsWhatsappPhoneText,
            children: [
              FcFieldRow(
                label: words.channelsNumber,
                controller: _number,
                hint: '+34600000000',
                pasteButton: true,
                autocorrect: false,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                error: words.channelProblem(
                  fieldProblem(channel.id, 'number', _number.text),
                ),
                onSubmitted: (_) => _getCode(),
              ),
              FcRow(
                icon: FcIcon.scan,
                title: words.channelsWhatsappUseQr,
                subtitle: words.channelsWhatsappUseQrText,
                onTap: () => setState(() => _request = const LinkByQr()),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: BackgroundNote(channelId: 'whatsapp')),
        SliverPadding(
          padding: EdgeInsets.only(bottom: FcWidth.of(context).margin),
        ),
      ],
    );
  }
}
