import '../../foundation/icons.dart';
import '../../foundation/palette.dart';

/// The symbol that goes with a tone, so that color is never the only sign.
FcIcon iconOfTone(FcTone tone) => switch (tone) {
  FcTone.needsYou => FcIcon.approval,
  FcTone.danger => FcIcon.failed,
  FcTone.success => FcIcon.done,
  FcTone.info || FcTone.neutral => FcIcon.info,
};
