import 'package:fc_runtime/fc_runtime.dart' show ToolActionSummary;

import '../phone_tool.dart';
import 'agent_chats.dart';
import 'screen_card.dart';
import 'screen_deal.dart';
import 'screen_hands.dart';
import 'screen_picture.dart';
import 'screen_session.dart';
import 'screen_step.dart';
import 'screen_target.dart';

/// The card for one touch that is asked about by itself. Keeps what it says, so
/// that nothing else is done afterwards.
ToolActionSummary cardOfTouch(
  ToolRequest request,
  ScreenSession control,
  ScreenDealKind kind,
  AgentChats agentChats,
) {
  final callId = _callOf(request);
  control.deals[callId] = null;
  final deal = ScreenHands.dealIn(
    kind,
    _seen(control),
    ScreenTargets(control, control.told),
    ScreenStep(kind.name, request.arguments),
  );
  control.deals[callId] = deal;
  return dealCard(request, deal, isWithAgent: agentChats.isIn(deal));
}

/// The same for typing a password the user has written in a message.
ToolActionSummary cardOfSecret(ToolRequest request, ScreenSession control) {
  final seen = _seen(control);
  final secret = ScreenHands.secretIn(
    seen,
    ScreenTargets(control, control.told),
    ScreenStep('type_secret', request.arguments),
  );
  control.secrets[_callOf(request)] = secret;
  return secretCard(request, seen.view, secret.field, secret.text.length);
}

String _callOf(ToolRequest request) =>
    request.context.callId ??
    (throw const PhoneToolError('Begin with action open_app.'));

ScreenPicture _seen(ScreenSession control) =>
    control.seen ?? (throw const PhoneToolError('Look at the screen first.'));
