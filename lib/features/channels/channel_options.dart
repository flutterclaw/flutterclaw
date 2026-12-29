import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'access_desk.dart';
import 'channel_logic.dart';

/// How a messenger is answered: switches that are saved at once.
class ChannelOptions extends StatelessWidget {
  const ChannelOptions({
    required this.settings,
    required this.fields,
    required this.onChange,
    super.key,
  });

  final Map<String, Object?> settings;

  /// The switches this messenger has besides the usual ones.
  final List<ChannelField> fields;
  final ValueChanged<AccessChange> onChange;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcSection(
      header: words.channelsOptions,
      children: [
        FcSwitchRow(
          title: words.channelsProgress,
          subtitle: words.channelsProgressText,
          value: settings['show_progress'] != false,
          onChanged: (value) => onChange((_) => {'show_progress': value}),
        ),
        FcSwitchRow(
          title: words.channelsVoiceReplies,
          subtitle: words.channelsVoiceRepliesText,
          value: isOn(settings['voice_replies']),
          onChanged: (value) =>
              onChange((_) => {'voice_replies': value ? true : null}),
        ),
        for (final field in fields)
          if (switch (field.key) {
                'link_previews' => (
                  words.channelsLinkPreviews,
                  words.channelsLinkPreviewsText,
                ),
                'read_receipts' => (
                  words.channelsReadReceipts,
                  words.channelsReadReceiptsText,
                ),
                'sign_answers' => (
                  words.channelsSigned,
                  words.channelsSignedText,
                ),
                _ => null,
              }
              case (final title, final text))
            FcSwitchRow(
              title: title,
              subtitle: text,
              value: isOn(settings[field.key], atFirst: field.isOnAtFirst),
              onChanged: (value) => onChange(
                (_) => {field.key: value == field.isOnAtFirst ? null : value},
              ),
            ),
      ],
    );
  }
}

/// The choice between the user's own number and one for the agent.
List<Widget> whoseNumber(
  Words words, {
  required bool isOwn,
  required ValueChanged<bool> onChange,
}) => [
  FcCheckRow.single(
    title: words.channelsWhatsappSelf,
    subtitle: words.channelsWhatsappSelfText,
    selected: isOwn,
    onTap: () => onChange(true),
  ),
  FcCheckRow.single(
    title: words.channelsWhatsappOther,
    subtitle: words.channelsWhatsappOtherText,
    selected: !isOwn,
    onTap: () => onChange(false),
  ),
];
