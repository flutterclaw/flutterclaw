import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ai.flutterclaw/design/dialogs');
  late MethodCall asked;
  Object? answer;

  setUp(() {
    FcNativeDialogs.debugAvailable = true;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      asked = call;
      return answer;
    });
  });
  tearDown(() {
    FcNativeDialogs.debugAvailable = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('an alert returns the button and the text', () async {
    answer = {'index': 1, 'text': 'Molty'};
    final result = await FcNativeDialogs.alert(
      title: 'Rename',
      buttons: const [
        FcNativeButton('Cancel', role: FcNativeButtonRole.cancel),
        FcNativeButton('Save', preferred: true),
      ],
      field: const FcNativeField(text: 'Vera', hint: 'Name'),
    );
    expect(result, (index: 1, text: 'Molty'));
    expect(asked.method, 'alert');
    expect(asked.arguments, {
      'title': 'Rename',
      'buttons': [
        {
          'label': 'Cancel',
          'role': 'cancel',
          'preferred': false,
          'enabled': true,
        },
        {'label': 'Save', 'role': 'normal', 'preferred': true, 'enabled': true},
      ],
      'field': {
        'text': 'Vera',
        'hint': 'Name',
        'secret': false,
        'required': true,
      },
    });
  });

  test('a menu returns the way to the entry, or null', () async {
    answer = [2, 0];
    Future<List<int>?> open() => FcNativeDialogs.menu(
      anchor: const Rect.fromLTWH(10, 20, 44, 44),
      items: const [FcNativeMenuItem('Rename', symbol: 'pencil')],
    );
    expect(await open(), [2, 0]);
    final arguments = asked.arguments as Map<Object?, Object?>;
    expect(arguments['anchor'], [10.0, 20.0, 44.0, 44.0]);
    answer = null;
    expect(await open(), isNull);
  });

  testWidgets('what nobody can see opens no dialog of the system', (
    tester,
  ) async {
    late BuildContext context;
    for (final isVisible in [true, false]) {
      await tester.pumpWidget(
        Visibility(
          visible: isVisible,
          maintainState: true,
          child: Builder(
            builder: (inside) {
              context = inside;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(FcNativeDialogs.canShowFor(context), isVisible);
    }
    await FcNativeDialogs.close();
    expect(asked.method, 'close');
  });

  test('outside of iOS there is nothing to ask', () async {
    FcNativeDialogs.debugAvailable = null;
    expect(FcNativeDialogs.isAvailable, isFalse);
    expect(FcNativeDialogs.hasMenus, isFalse);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });
}
