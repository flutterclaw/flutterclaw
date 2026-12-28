import 'dart:io';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the README shows the page of this test', () {
    final page = RegExp(
      '```dart\n(.*?)```',
      dotAll: true,
    ).firstMatch(File('README.md').readAsStringSync())!.group(1)!;
    final code = page.substring(page.indexOf('class NotesPage extends'));
    expect(File('test/readme_test.dart').readAsStringSync(), contains(code));
  });

  for (final language in DesignLanguage.values) {
    testWidgets('and it works, ${language.name}', (tester) async {
      await tester.pumpFcApp(
        home: const NotesPage(),
        look: FcLook(language, textScale: 2),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Call Ben'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.text('Call Ben'), findsNothing);
      expect(find.text('Deleted'), findsOneWidget);
    });
  }
}

class NotesPage extends StatefulWidget {
  const NotesPage({super.key});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final List<String> _notes = ['Buy tickets', 'Call Ben'];

  Future<void> _delete(String note) async {
    final isSure = await showFcConfirm(
      context,
      title: 'Delete “$note”?',
      confirm: 'Delete',
      destructive: true,
    );
    if (!isSure || !mounted) return;
    setState(() => _notes.remove(note));
    showFcNotice(context, 'Deleted');
  }

  @override
  Widget build(BuildContext context) => FcPage(
    title: 'Notes',
    grouped: true,
    slivers: [
      if (_notes.isEmpty)
        const SliverFillRemaining(
          hasScrollBody: false,
          child: FcEmpty(icon: FcIcon.files, title: 'No notes'),
        )
      else
        FcSliverSection(
          footer: 'A tap deletes a note.',
          itemCount: _notes.length,
          itemBuilder: (context, index) =>
              FcRow(title: _notes[index], onTap: () => _delete(_notes[index])),
        ),
    ],
  );
}
