// Pages of other apps that open with an intent. Android only.
// Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/intents.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Intents.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
class PageIntent {
  PageIntent({
    required this.action,
    required this.address,
    required this.type,
    required this.packageName,
    required this.page,
    required this.extras,
  });

  /// `VIEW` when it is null and there is something to show, or else none.
  String? action;
  String? address;
  String? type;
  String? packageName;

  /// The class of one page of [packageName].
  String? page;

  /// Texts, whole and other numbers, yes or no, and lists of texts.
  Map<String, Object> extras;
}

class IntentTarget {
  IntentTarget({
    required this.packageName,
    required this.name,
    required this.isChoice,
  });

  String packageName;
  String name;

  /// Several apps can do it, and the system lets the user choose.
  bool isChoice;
}

/// A page that other apps may start, and with what.
class IntentPage {
  IntentPage({
    required this.name,
    required this.label,
    required this.actions,
    required this.addresses,
    required this.types,
  });

  String name;
  String label;
  List<String> actions;

  /// Such as `https://example.com/shop`, or only the scheme.
  List<String> addresses;
  List<String> types;
}

/// Fails with `notFound` when no app does what is wanted, and with `protected`
/// for this app itself.
@HostApi()
abstract class IntentsHostApi {
  @async
  IntentTarget resolve(PageIntent intent);

  /// Only while the app is on screen. Fails with `notFound` when it would be
  /// another app than [expectedPackage] by now. Nothing of this app is lent to
  /// the other one.
  @async
  void start(PageIntent intent, String expectedPackage);

  @async
  List<IntentPage> pages(String packageName);
}
