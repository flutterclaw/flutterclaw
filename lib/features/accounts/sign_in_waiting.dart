import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'browser_sign_in.dart';
import 'pasted_address.dart';

/// What stands on the page while the user is in the browser.
class SignInWaitingView extends ConsumerWidget {
  const SignInWaitingView({
    required this.progress,
    required this.company,
    required this.onCancel,
    super.key,
  });

  final SignInProgress progress;

  /// The name of the company.
  final String company;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final type = context.type;
    final colors = context.colors;
    final (Uri? page, String? code) = switch (progress) {
      SignInWaiting(:final page, :final code) => (page, code),
      _ => (null, null),
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(
        FcWidth.of(context).margin,
        FcSpace.x8,
        FcWidth.of(context).margin,
        FcSpace.x8,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: Column(
            children: [
              FcSpinner(size: FcSpace.x8, label: words.accountsWaiting),
              const SizedBox(height: FcSpace.x4),
              Semantics(
                liveRegion: true,
                header: true,
                child: WholeWords(
                  words.accountsFinishInBrowser,
                  textAlign: TextAlign.center,
                  style: type.heading.copyWith(color: colors.text),
                ),
              ),
              const SizedBox(height: FcSpace.x1),
              WholeWords(
                code == null
                    ? words.accountsFinishText
                    : words.accountsFinishCode,
                textAlign: TextAlign.center,
                style: type.callout.copyWith(color: colors.textSecondary),
              ),
              if (code != null) ...[
                const SizedBox(height: FcSpace.x4),
                FcCard(
                  child: Center(
                    child: WholeWords(
                      code,
                      textDirection: TextDirection.ltr,
                      style: type.title.copyWith(
                        fontFamily: type.code.fontFamily,
                        fontFamilyFallback: type.code.fontFamilyFallback,
                        color: colors.text,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: FcSpace.x3),
                FcButton(
                  label: words.accountsCopyCode,
                  icon: FcIcon.copy,
                  kind: FcButtonKind.secondary,
                  onPressed: () =>
                      unawaited(copyText(context, code, isSecret: true)),
                ),
              ],
              const SizedBox(height: FcSpace.x6),
              if (page != null)
                FcButton(
                  label: words.accountsOpenAgain,
                  kind: FcButtonKind.secondary,
                  onPressed: () => unawaited(
                    attempt(
                      context,
                      () => ref
                          .read(lockProvider)
                          .signIn(() => ref.read(outsideProvider).browse(page)),
                    ),
                  ),
                ),
              const SizedBox(height: FcSpace.x2),
              FcButton(
                label: words.appCancel,
                kind: FcButtonKind.plain,
                onPressed: onCancel,
              ),
              if (progress case SignInWaiting(:final id, code: null)) ...[
                const SizedBox(height: FcSpace.x6),
                PastedAddress(
                  company: company,
                  onAddress: (address) =>
                      ref.read(thisPhoneProvider).accounts.endedAt(id, address),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
