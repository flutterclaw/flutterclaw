import 'package:meta/meta.dart';

/// Pages of other apps, started with an intent. Android only.
abstract interface class AppPages {
  /// The app that would open for [intent]. Null when none does what is wanted.
  Future<AppTarget?> targetOf(AppIntent intent);

  /// Starts [target] and no other app. Only while the app is on the screen. This
  /// app is never started, and nothing of it is lent to the other one.
  Future<void> start(AppIntent intent, {required AppTarget target});

  /// The pages of the app [appId] that others may start. Null when there is no
  /// such app.
  Future<List<AppPage>?> of(String appId);
}

/// What Android calls an intent.
@immutable
final class AppIntent {
  const AppIntent({
    this.action,
    this.address,
    this.type,
    this.appId,
    this.page,
    this.extras = const {},
  });

  /// Such as `android.intent.action.DIAL`. Null shows [address], or
  /// opens [page] when there is none.
  final String? action;
  final Uri? address;
  final String? type;
  final String? appId;

  /// The name of an [AppPage] of [appId].
  final String? page;

  /// Texts, numbers, yes or no, and lists of texts.
  final Map<String, Object> extras;
}

@immutable
final class AppTarget {
  const AppTarget({
    required this.id,
    required this.name,
    this.isChoice = false,
  });

  final String id;
  final String name;

  /// Several apps can do it, and the system asks the user for one.
  final bool isChoice;
}

@immutable
final class AppPage {
  const AppPage({
    required this.name,
    this.label = '',
    this.actions = const [],
    this.addresses = const [],
    this.types = const [],
  });

  final String name;
  final String label;
  final List<String> actions;

  /// Such as `https://example.com/shop`, or only a scheme.
  final List<String> addresses;
  final List<String> types;
}
