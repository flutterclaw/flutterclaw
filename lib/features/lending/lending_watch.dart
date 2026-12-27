import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

/// Builds again when the user's decisions or the permissions of the system
/// change.
class LendingWatch extends StatelessWidget {
  const LendingWatch({
    required this.book,
    required this.phone,
    required this.builder,
    super.key,
  });

  final LendingBook book;
  final Phone phone;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: book.changes,
    builder: (context, _) => StreamBuilder(
      stream: phone.changes,
      builder: (context, _) => builder(context),
    ),
  );
}
