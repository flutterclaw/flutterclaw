import 'package:fc_design/fc_design.dart';
import 'package:fc_runtime/fc_runtime.dart' show hasStars;
import 'package:flutter/widgets.dart';

import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'service_words.dart';

/// Why a service can't be used, and what helps.
class ServiceProblem extends StatelessWidget {
  const ServiceProblem({
    required this.service,
    required this.isBusy,
    required this.onSignIn,
    required this.onKey,
    required this.onAddress,
    required this.onAgain,
    super.key,
  });

  final McpServer service;
  final bool isBusy;

  /// Opens the page of the service, where the user signs in.
  final VoidCallback onSignIn;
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
    // Most services work with an account. One that only takes keys says so then.
    final canSignIn =
        needsKey &&
        !isInAddress &&
        Connector.of(service)?.login != ConnectorLogin.key;
    final hasEnded = service.signIn == McpSignIn.ended;
    final name = words.serviceName(service);
    final details = said(service.error);
    final text = hasEnded
        ? words.connectorEndedText
        : canSignIn && !service.hasCredential
        ? null
        : isInAddress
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
                    hasEnded
                        ? words.connectorEnded(name)
                        : canSignIn && !service.hasCredential
                        ? words.connectorWants(name)
                        : needsKey && service.hasCredential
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
                    label: canSignIn
                        ? hasEnded
                              ? words.connectorSignInAgain
                              : words.connectorSignIn
                        : isInAddress
                        ? words.servicesAddressChange
                        : needsKey
                        ? words.servicesEnterKey
                        : words.appTryAgain,
                    busy: isBusy,
                    onPressed: canSignIn
                        ? onSignIn
                        : isInAddress
                        ? onAddress
                        : needsKey
                        ? onKey
                        : onAgain,
                  ),
                ),
                // Nobody can know which of the two the service has refused.
                if (isInAddress || canSignIn && !hasEnded) ...[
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
