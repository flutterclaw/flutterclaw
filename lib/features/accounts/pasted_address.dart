import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'key_words.dart';

/// The address at which a browser ended after a sign-in, if [text] is one. It
/// says in its query how the sign-in went.
Uri? endOfSignIn(String text) {
  final typed = text.trim();
  if (typed.isEmpty || typed.contains(RegExp(r'\s'))) return null;
  // Browsers hide the start when they show an address.
  final address = Uri.tryParse(typed.contains('://') ? typed : 'http://$typed');
  if (address == null || address.host.isEmpty) return null;
  final answer = address.queryParameters;
  return answer.containsKey('code') || answer.containsKey('error')
      ? address
      : null;
}

/// The way out when the browser does not come back to the app: its last address
/// has everything the sign-in needs.
class PastedAddress extends StatefulWidget {
  const PastedAddress({
    required this.company,
    required this.onAddress,
    super.key,
  });

  /// Whose sign-in this is.
  final String company;

  /// Goes on with the address. Throws a [Trouble] when it belongs to another
  /// sign-in.
  final Future<void> Function(Uri address) onAddress;

  @override
  State<PastedAddress> createState() => _PastedAddressState();
}

class _PastedAddressState extends State<PastedAddress> with Acting {
  final _address = TextEditingController();
  String? _refusal;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  /// When it works, the page goes on by itself.
  Future<void> _finish(Uri address) => act(() async {
    try {
      await widget.onAddress(address);
      _address.clear();
    } on Trouble catch (trouble) {
      if (!mounted) return;
      FcHaptics.failed();
      final words = context.words;
      setState(
        () => _refusal = trouble.kind == TroubleKind.rejected
            ? words.accountsPasteForeign
            : words.companyTrouble(trouble, widget.company),
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final address = endOfSignIn(_address.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          header: words.accountsPasteTitle,
          footer: words.accountsPasteText,
          children: [
            FcFieldRow(
              label: words.accountsAddressLabel,
              controller: _address,
              hint: 'http://localhost…?code=…',
              error:
                  _refusal ??
                  (address == null && _address.text.trim().isNotEmpty
                      ? words.accountsPasteOther
                      : null),
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              pasteButton: true,
              onChanged: (_) => setState(() => _refusal = null),
              onSubmitted: (_) {
                if (address != null) unawaited(_finish(address));
              },
            ),
          ],
        ),
        if (address != null) ...[
          const SizedBox(height: FcSpace.x3),
          FcButton(
            label: words.accountsContinue,
            busy: isBusy(),
            onPressed: () => unawaited(_finish(address)),
          ),
        ],
      ],
    );
  }
}
