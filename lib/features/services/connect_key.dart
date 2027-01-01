import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/services/app_services.dart';
import '../../words/words.dart';

/// Where to get the key of a service, and the field for it.
class ConnectKey extends ConsumerStatefulWidget {
  const ConnectKey({
    required this.name,
    required this.isBusy,
    required this.onKey,
    this.page,
    super.key,
  });

  /// What people call the service.
  final String name;

  /// Where the user makes a key. Null when nobody knows.
  final Uri? page;
  final bool isBusy;
  final ValueChanged<String> onKey;

  @override
  ConsumerState<ConnectKey> createState() => _ConnectKeyState();
}

class _ConnectKeyState extends ConsumerState<ConnectKey> {
  final _key = TextEditingController();

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _send() {
    final key = _key.text.trim();
    if (key.isNotEmpty && !widget.isBusy) widget.onKey(key);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.page case final page?) ...[
          Inset(
            child: WholeWords(
              words.connectorKeyText(widget.name),
              textAlign: TextAlign.center,
              style: context.type.callout.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: FcSpace.x4),
          Inset(
            child: FcButton(
              label: words.connectorKeyPage,
              kind: FcButtonKind.secondary,
              expand: true,
              onPressed: () => unawaited(
                attempt(
                  context,
                  () => ref
                      .read(lockProvider)
                      .signIn(() => ref.read(outsideProvider).browse(page)),
                ),
              ),
            ),
          ),
        ],
        FcSection(
          footer: words.connectorKeyKept,
          children: [
            FcFieldRow(
              label: words.servicesKey,
              controller: _key,
              textInputAction: TextInputAction.done,
              secret: true,
              autocorrect: false,
              pasteButton: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _send(),
            ),
          ],
        ),
        const SizedBox(height: FcSpace.x4),
        Inset(
          child: FcButton(
            label: words.servicesConnect,
            size: FcButtonSize.large,
            expand: true,
            busy: widget.isBusy,
            onPressed: _key.text.trim().isEmpty ? null : _send,
          ),
        ),
      ],
    );
  }
}
