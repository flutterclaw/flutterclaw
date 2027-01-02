import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../accounts/code_card.dart';
import '../accounts/pasted_address.dart';

/// What the app shows while the user signs in at a service in the browser.
class ConnectWaiting extends ConsumerStatefulWidget {
  const ConnectWaiting({
    required this.signIn,
    required this.name,
    required this.onCancel,
    super.key,
  });

  final ServiceSignIn signIn;

  /// What people call the service.
  final String name;
  final VoidCallback onCancel;

  @override
  ConsumerState<ConnectWaiting> createState() => _ConnectWaitingState();
}

class _ConnectWaitingState extends ConsumerState<ConnectWaiting> {
  /// The way around it is long to read, and hardly anybody needs it.
  bool _isStuck = false;

  Services get _services => ref.read(thisPhoneProvider).services;

  void _open() =>
      unawaited(attempt(context, () => _services.openPage(widget.signIn)));

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final type = context.type;
    final colors = context.colors;
    final code = widget.signIn.code;
    return Column(
      children: [
        const SizedBox(height: FcSpace.x4),
        FcSpinner(size: FcSpace.x8, label: words.accountsWaiting),
        const SizedBox(height: FcSpace.x4),
        Semantics(
          liveRegion: true,
          header: true,
          child: WholeWords(
            code == null
                ? words.accountsFinishInBrowser
                : words.connectorCodeTitle(widget.name),
            textAlign: TextAlign.center,
            style: type.heading.copyWith(color: colors.text),
          ),
        ),
        const SizedBox(height: FcSpace.x1),
        WholeWords(
          code == null
              ? words.accountsFinishText
              : words.connectorCodeText(widget.name),
          textAlign: TextAlign.center,
          style: type.callout.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: FcSpace.x6),
        if (code != null) ...[
          CodeCard(code),
          const SizedBox(height: FcSpace.x4),
          FcButton(
            label: words.connectorCodeOpen(widget.name),
            size: FcButtonSize.large,
            expand: true,
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: code)));
              _open();
            },
          ),
        ] else
          FcButton(
            label: words.accountsOpenAgain,
            kind: FcButtonKind.secondary,
            onPressed: _open,
          ),
        const SizedBox(height: FcSpace.x2),
        FcButton(
          label: words.appCancel,
          kind: FcButtonKind.plain,
          onPressed: widget.onCancel,
        ),
        // Nothing comes back with a code, so there is no address to paste.
        if (code == null) ...[
          const SizedBox(height: FcSpace.x6),
          if (_isStuck)
            PastedAddress(
              company: widget.name,
              onAddress: (address) =>
                  _services.endedAt(widget.signIn.id, address),
            )
          else
            FcButton(
              label: words.connectorStuck,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              onPressed: () => setState(() => _isStuck = true),
            ),
        ],
      ],
    );
  }
}
