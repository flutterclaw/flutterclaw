import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// Shows all of [error], what the program of a machine said about a run. The
/// pages themselves only show what `readableError` lets through.
void showRunError(BuildContext context, String error) => unawaited(
  showFcAlert(context, title: context.words.routinesDetails, message: error),
);
