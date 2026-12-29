import 'package:fc_design/fc_design.dart';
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
    required this.onAgain,
    super.key,
  });

  final McpServer service;
  final bool isBusy;
  final VoidCallback onKey;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final needsKey = service.state == McpConnectionState.needsLogin;
    final details = said(service.error);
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
                    needsKey
                        ? service.hasCredential
                              ? words.servicesRefused
                              : words.servicesWantsKey
                        : service.program == null
                        ? words.servicesUnreachable
                        : words.servicesProgramFailed,
                    style: context.type.headline,
                  ),
                ),
                if (details != null) ...[
                  const SizedBox(height: FcSpace.x1),
                  WholeWords(
                    words.servicesDetails(details),
                    style: context.type.callout,
                  ),
                ],
                const SizedBox(height: FcSpace.x3),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FcButton(
                    label: needsKey
                        ? words.servicesEnterKey
                        : words.appTryAgain,
                    busy: isBusy,
                    onPressed: needsKey ? onKey : onAgain,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
