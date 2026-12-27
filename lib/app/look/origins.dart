import 'package:fc_client/fc_client.dart' show ChatOrigin;
import 'package:fc_design/fc_design.dart' show FcIcon;

import '../../words/words.dart';

/// The name of a messenger or a device, as the machine calls it.
String originName(String origin) =>
    _names[origin.toLowerCase()] ??
    (origin.isEmpty
        ? origin
        : origin.replaceRange(0, 1, origin[0].toUpperCase()));

const _names = {
  'telegram': 'Telegram',
  'whatsapp': 'WhatsApp',
  'discord': 'Discord',
  'slack': 'Slack',
  'signal': 'Signal',
  'imessage': 'iMessage',
  'bluebubbles': 'iMessage',
  'matrix': 'Matrix',
  'email': 'Email',
  'sms': 'SMS',
  'msteams': 'Microsoft Teams',
  'googlechat': 'Google Chat',
  'webchat': 'WebChat',
};

extension ChatOriginLook on ChatOrigin {
  FcIcon get icon => switch (this) {
    ChatOrigin.app => FcIcon.phone,
    ChatOrigin.terminal => FcIcon.terminal,
    ChatOrigin.channel => FcIcon.message,
    ChatOrigin.routine => FcIcon.routines,
    ChatOrigin.helper => FcIcon.helper,
    ChatOrigin.api => FcIcon.code,
  };
}

extension OriginWords on Words {
  String origin(ChatOrigin origin) => switch (origin) {
    ChatOrigin.app => chatOriginApp,
    ChatOrigin.terminal => chatOriginTerminal,
    ChatOrigin.channel => chatOriginChannel,
    ChatOrigin.routine => chatOriginRoutine,
    ChatOrigin.helper => chatOriginHelper,
    ChatOrigin.api => chatOriginApi,
  };
}
