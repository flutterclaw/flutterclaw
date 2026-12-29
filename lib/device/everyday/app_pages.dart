import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';

/// Pages of other apps, started with an intent of Android.
final class PhoneAppPages implements AppPages {
  const PhoneAppPages(this._intents);

  final native.NativeIntents _intents;

  @override
  Future<AppTarget?> targetOf(AppIntent intent) =>
      _orNull('find an app for this', () async {
        final target = await _intents.resolve(_native(intent));
        return AppTarget(
          id: target.packageName,
          name: target.name.isEmpty ? target.packageName : target.name,
          isChoice: target.isChoice,
        );
      });

  @override
  Future<void> start(AppIntent intent, {required AppTarget target}) => guard(
    'start this app',
    () => _intents.start(_native(intent), expectedPackage: target.id),
  );

  @override
  Future<List<AppPage>?> of(String appId) =>
      _orNull('read what this app offers', () async {
        return [
          for (final page in await _intents.pages(appId))
            AppPage(
              name: page.name,
              label: page.label,
              actions: page.actions,
              addresses: page.addresses,
              types: page.types,
            ),
        ];
      });

  static Future<T?> _orNull<T>(String what, Future<T> Function() call) =>
      guard(what, () async {
        try {
          return await call();
        } on native.NativeException catch (error) {
          if (error.code == native.NativeErrorCode.notFound) return null;
          rethrow;
        }
      });

  static native.PageIntent _native(AppIntent intent) => native.PageIntent(
    action: intent.action,
    address: intent.address?.toString(),
    type: intent.type,
    packageName: intent.appId,
    page: intent.page,
    extras: intent.extras,
  );
}
