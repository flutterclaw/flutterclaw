import 'package:fc_design/fc_design.dart' show FcColors;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// Stands where a part of a page could not be built. Nothing around it can be
/// trusted, so it needs nothing from there.
class BrokenPart extends StatelessWidget {
  const BrokenPart({super.key});

  @override
  Widget build(BuildContext context) {
    final platform = WidgetsBinding.instance.platformDispatcher;
    final words = lookupWords(
      basicLocaleListResolution(platform.locales, Words.supportedLocales),
    );
    final colors = FcColors.ios(brightness: platform.platformBrightness);
    return Directionality(
      textDirection: words.localeName.startsWith(RegExp('ar|fa|he|ur'))
          ? TextDirection.rtl
          : TextDirection.ltr,
      child: ColoredBox(
        color: colors.groupedPage,
        child: Center(
          // It can be as small as a row.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Text.rich(
              TextSpan(
                text: '${words.bootErrorTitle}\n',
                style: TextStyle(
                  color: colors.text,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
                children: [
                  TextSpan(
                    text: words.bootErrorText,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
