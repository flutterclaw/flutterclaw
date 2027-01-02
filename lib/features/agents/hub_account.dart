import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/skill_needs.dart';

/// Where ClawHub hands out tokens.
final Uri hubTokenPage = Uri.https('clawhub.ai', '/settings');

/// Signs in to ClawHub with a token, or out again.
Future<void> showHubAccount(BuildContext context) => showFcSheet<void>(
  context,
  title: context.words.agentsHub,
  initial: 0.9,
  builder: (context) => const _HubAccount(),
);

class _HubAccount extends ConsumerStatefulWidget {
  const _HubAccount();

  @override
  ConsumerState<_HubAccount> createState() => _HubAccountState();
}

class _HubAccountState extends ConsumerState<_HubAccount> with Acting {
  final _text = TextEditingController();

  /// The token that ClawHub did not know.
  String? _unknown;

  PhoneAgents get _agents => ref.read(thisPhoneProvider).agents;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _token => _text.text.trim();
  bool get _hasSpaces => _token.contains(RegExp(r'\s'));
  bool get _isReady => _token.length >= 8 && !_hasSpaces;

  Future<void> _signIn() async {
    if (!_isReady || isBusy()) return;
    final token = _token;
    await act(say: context.words.skillTrouble, () async {
      final isKnown = await _agents.signInToHub(token);
      if (!mounted) return;
      if (isKnown) {
        _text.clear();
        Navigator.pop(context);
      } else {
        FcHaptics.failed();
        setState(() => _unknown = token);
      }
    });
  }

  Future<void> _signOut() => act(() async {
    await _agents.signOutOfHub();
    if (mounted) Navigator.pop(context);
  });

  String? _error(Words words) {
    if (_hasSpaces) return words.agentsHubNotToken;
    return _token.isNotEmpty && _token == _unknown
        ? words.agentsHubUnknown
        : null;
  }

  @override
  Widget build(BuildContext context) => Loaded<bool>(
    load: _agents.isSignedInToHub,
    waiting: const FcSkeleton.rows(3, leading: false),
    builder: (context, isSignedIn, _) => ListView(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        ...isSignedIn ? _account(context.words) : _form(context.words),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    ),
  );

  List<Widget> _account(Words words) => [
    FcSection(
      footer: words.agentsHubTokenText,
      children: [
        FcRow(
          icon: FcIcon.check,
          title: words.agentsHubSignedIn,
          subtitle: hubTokenPage.host,
        ),
        FcButtonRow(
          label: words.agentsHubSignOut,
          onPressed: isBusy() ? null : () => unawaited(_signOut()),
        ),
      ],
    ),
  ];

  List<Widget> _form(Words words) => [
    FcSection(
      footer: words.agentsHubText,
      children: [
        FcRow(
          icon: FcIcon.link,
          title: words.agentsHubGet,
          subtitle: hubTokenPage.host,
          onTap: () => unawaited(
            attempt(
              context,
              () => ref.read(outsideProvider).browse(hubTokenPage),
            ),
          ),
        ),
      ],
    ),
    FcSection(
      footer: words.agentsHubTokenText,
      children: [
        FcFieldRow(
          label: words.agentsHubToken,
          controller: _text,
          error: _error(words),
          secret: true,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          pasteButton: true,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => unawaited(_signIn()),
        ),
      ],
    ),
    BottomAction(
      child: FcButton(
        label: words.appSave,
        size: FcButtonSize.large,
        expand: true,
        busy: isBusy(),
        onPressed: _isReady ? () => unawaited(_signIn()) : null,
      ),
    ),
  ];
}
