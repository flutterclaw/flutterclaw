import 'package:fc_design/fc_design.dart';
import 'package:fc_runtime/fc_runtime.dart' show hasStars;
import 'package:flutter/widgets.dart';

import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// Why a service can't be used, and what helps.
class ServiceProblem extends StatelessWidget {
  const ServiceProblem({
    required this.service,
    required this.isBusy,
    required this.onKey,
    required this.onAddress,
    required this.onAgain,
    super.key,
  });

  final McpServer service;
  final bool isBusy;
  final VoidCallback onKey;

  /// Asks for the address, when the key belongs in there.
  final VoidCallback onAddress;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final needsKey = service.state == McpConnectionState.needsLogin;
    final isInAddress =
        needsKey &&
        switch (service.url) {
          final url? => hasStars(url),
          null => false,
        };
    final details = said(service.error);
    final text = isInAddress
        ? words.servicesAddressKeyText
        : details == null
        ? null
        : words.servicesDetails(details);
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: FcCard(
            tone: FcTone.danger,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: WholeWords(
                    needsKey && service.hasCredential
                        ? words.servicesRefused
                        : isInAddress
                        ? words.servicesAddressKey
                        : needsKey
                        ? words.servicesWantsKey
                        : service.program == null
                        ? words.servicesUnreachable
                        : words.servicesProgramFailed,
                    style: context.type.headline,
                  ),
                ),
                if (text != null) ...[
                  const SizedBox(height: FcSpace.x1),
                  WholeWords(text, style: context.type.callout),
                ],
                const SizedBox(height: FcSpace.x3),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FcButton(
                    label: isInAddress
                        ? words.servicesAddressChange
                        : needsKey
                        ? words.servicesEnterKey
                        : words.appTryAgain,
                    busy: isBusy,
                    onPressed: isInAddress
                        ? onAddress
                        : needsKey
                        ? onKey
                        : onAgain,
                  ),
                ),
                // Nobody can know which of the two the service has refused.
                if (isInAddress) ...[
                  const SizedBox(height: FcSpace.x2),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FcButton(
                      label: words.servicesEnterKey,
                      kind: FcButtonKind.secondary,
                      onPressed: isBusy ? null : onKey,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
