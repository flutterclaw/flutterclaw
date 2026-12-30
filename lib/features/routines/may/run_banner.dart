import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Something the last run left out, with what the user can do about it.
class RunBanner extends StatelessWidget {
  const RunBanner({
    required this.text,
    required this.action,
    required this.onAction,
    super.key,
  });

  final String text;
  final String action;

  /// Null when it cannot be done here.
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(margin, FcSpace.x4, margin, 0),
      child: FcBanner(
        tone: FcTone.needsYou,
        text: text,
        action: onAction == null ? null : action,
        onAction: onAction,
      ),
    );
  }
}
