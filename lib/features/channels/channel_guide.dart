import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'background_note.dart';
import 'channel_logic.dart';
import 'channel_refusal.dart';
import 'channel_words.dart';
import 'guide_steps.dart';

/// Connects a messenger in a few steps, made from what it asks for and from help
/// written for it.
class ChannelGuide extends ConsumerStatefulWidget {
  const ChannelGuide({
    required this.channel,
    required this.onConnected,
    this.onCancel,
    super.key,
  });

  final ChannelView channel;

  /// With the link that invites a Discord bot, where there is one.
  final ValueChanged<Uri?> onConnected;

  /// Set when something that is connected is being changed.
  final VoidCallback? onCancel;

  @override
  ConsumerState<ChannelGuide> createState() => _ChannelGuideState();
}

class _ChannelGuideState extends ConsumerState<ChannelGuide> with Acting {
  late final List<ChannelField> _fields = ref
      .read(thisPhoneProvider)
      .channels
      .fieldsOf(widget.channel.id);
  final Map<String, TextEditingController> _texts = {};
  final Map<String, bool> _switches = {};
  Map<String, Object?> _before = const {};
  Trouble? _trouble;

  /// Set once the messenger is connected, until this form is gone.
  bool _isDone = false;

  String get _id => widget.channel.id;

  TextEditingController _textOf(String key) => _texts.putIfAbsent(
    key,
    () => TextEditingController()..addListener(_onTyped),
  );

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final Map<String, Object?> settings;
    try {
      settings = await ref.read(thisPhoneProvider).channels.settingsOf(_id);
    } on Exception catch (error, trace) {
      if (mounted) setState(() => _trouble = troubleOf(error, trace));
      return;
    }
    if (!mounted) return;
    setState(() {
      _before = settings;
      for (final field in _fields) {
        if (field.isSwitch) {
          // Not over what was chosen while this was on its way.
          _switches.putIfAbsent(
            field.key,
            () => isOn(settings[field.key], atFirst: field.isOnAtFirst),
          );
        } else if (!field.isSecret &&
            settings[field.key] != null &&
            _textOf(field.key).text.isEmpty) {
          _textOf(field.key).text = '${settings[field.key]}';
        }
      }
    });
  }

  @override
  void dispose() {
    for (final text in _texts.values) {
      text.dispose();
    }
    super.dispose();
  }

  /// What the fields held last, to tell typing from moving the cursor.
  String _typed = '';

  void _onTyped() {
    final now = _texts.values.map((text) => text.text).join('\n');
    if (now == _typed || !mounted) return;
    setState(() {
      _typed = now;
      _trouble = null;
    });
  }

  /// What must not be repeated by an error, as it was typed and as it was sent.
  List<String> get _secrets => [
    for (final field in _fields)
      if (field.isSecret) ...[
        _textOf(field.key).text,
        cleanValue(_id, field.key, _textOf(field.key).text),
      ],
  ];

  /// Whether a field may stay empty, because what it holds is kept already.
  bool _isKept(ChannelField field) => widget.onCancel != null && field.isSecret;

  bool get _isReady => _fields.every(
    (field) =>
        field.isSwitch ||
        (_textOf(field.key).text.trim().isEmpty && _isKept(field)) ||
        isFilled(_id, field, _textOf(field.key).text),
  );

  /// With [canWait] what was typed is kept although the messenger cannot be
  /// asked about it now.
  Future<void> _connect({bool canWait = false}) async {
    if (!_isReady || isBusy() || _isDone) return;
    final settings = <String, Object?>{};
    final secrets = <String, String?>{};
    for (final field in _fields) {
      if (field.isSwitch) {
        final on = _switches[field.key] ?? false;
        if (on) {
          settings[field.key] = true;
        } else if (_before.containsKey(field.key)) {
          settings[field.key] = null;
        }
        continue;
      }
      final value = cleanValue(_id, field.key, _textOf(field.key).text);
      if (field.isSecret) {
        if (value.isNotEmpty) secrets[field.key] = value;
      } else if (value.isNotEmpty) {
        settings[field.key] = value;
      } else if (_before.containsKey(field.key)) {
        settings[field.key] = null;
      }
    }
    final invite = _id == 'discord'
        ? discordInvite(secrets['token'] ?? '')
        : null;
    setState(() => _trouble = null);
    await act(() async {
      try {
        await ref
            .read(thisPhoneProvider)
            .channels
            .save(_id, settings: settings, secrets: secrets, canWait: canWait);
      } on Trouble catch (trouble) {
        if (!mounted) return;
        FcHaptics.failed();
        setState(() => _trouble = trouble);
        return;
      }
      if (!mounted) return;
      FcHaptics.finished();
      _isDone = true;
      widget.onConnected(invite);
    });
  }

  /// A field of the form, ready to be put into a step.
  Widget _field(ChannelField field) {
    final words = context.words;
    if (field.isSwitch) {
      final (title, subtitle) = switch (field.key) {
        'remove_webhook' => (
          words.channelsRemoveWebhook,
          words.channelsRemoveWebhookText,
        ),
        'link_previews' => (
          words.channelsLinkPreviews,
          words.channelsLinkPreviewsText,
        ),
        _ => (field.label, field.help),
      };
      return FcSwitchRow(
        title: title,
        subtitle: subtitle,
        value: _switches[field.key] ?? false,
        onChanged: (value) => setState(() => _switches[field.key] = value),
      );
    }
    final hint = switch ((_id, field.key)) {
      ('telegram', 'token') => '123456789:AAE…',
      ('discord', 'token') => '',
      ('slack', 'bot_token') => 'xoxb-…',
      ('slack', 'app_token') => 'xapp-…',
      ('signal', 'url') => 'http://192.168.1.10:8080',
      ('signal', 'number') => '+34600000000',
      ('signal', 'login') => words.channelsProxyHint,
      _ => field.example ?? '',
    };
    final text = _textOf(field.key);
    return FcFieldRow(
      label: words.channelField(_id, field.key) ?? field.label,
      controller: text,
      hint: _isKept(field) ? words.channelsKept : hint,
      secret: field.isSecret,
      pasteButton: true,
      autocorrect: false,
      keyboardType: switch (field.key) {
        'url' => TextInputType.url,
        'number' => TextInputType.phone,
        _ => null,
      },
      textInputAction: field.key == _fields.lastOrNull?.key
          ? TextInputAction.done
          : TextInputAction.next,
      error: words.channelProblem(fieldProblem(_id, field.key, text.text)),
      onSubmitted: (_) => unawaited(_connect()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final channel = widget.channel;
    final trouble = _trouble;
    final invite = _id == 'discord'
        ? discordInvite(_textOf('token').text)
        : null;
    final steps = guideSteps(
      context,
      ref,
      channelId: _id,
      fields: _fields,
      field: _field,
      invite: invite,
      aboutServer: isExposed(_id, 'url', _texts['url']?.text ?? '')
          ? words.channelsNotPrivate
          : null,
    );
    final cancel = widget.onCancel;
    final margin = FcWidth.of(context).margin;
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
        trouble: trouble == null
            ? null
            : words.channelTrouble(trouble, channel, secrets: _secrets),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x1,
          children: [
            FcButton(
              label: cancel == null ? words.channelsConnect : words.appSave,
              size: FcButtonSize.large,
              expand: true,
              busy: isBusy(),
              onPressed: _isReady ? () => unawaited(_connect()) : null,
            ),
            if (trouble != null && trouble.isAboutReaching)
              FcButton(
                label: words.channelsSaveForLater,
                kind: FcButtonKind.plain,
                expand: true,
                onPressed: _isReady && !isBusy()
                    ? () => unawaited(_connect(canWait: true))
                    : null,
              ),
          ],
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
            text: switch (_id) {
              'telegram' => words.channelsGuideTelegram,
              'discord' => words.channelsGuideDiscord,
              'slack' => words.channelsGuideSlack,
              'signal' => words.channelsGuideSignal,
              _ => null,
            },
          ),
        ),
        ...steps,
        SliverToBoxAdapter(child: BackgroundNote(channelId: _id)),
        SliverPadding(padding: EdgeInsets.only(bottom: margin)),
      ],
    );
  }
}
