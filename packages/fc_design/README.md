# fc_design

Everything FlutterClaw's screens are made of. A screen says what is on it; the
package decides how that looks and behaves on iOS and on Android, and takes care of
large text, screen readers, keyboards, right-to-left languages, dark mode and less
motion. How it should look is in [design.md](../../docs/architecture/design.md).

## A screen

```dart
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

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
```

`test/readme_test.dart` runs this page.

## Which part for what

| You need | Take |
|---|---|
| The root, the destinations, a list beside its details | `FcApp`, `FcShell`, `FcPanes` |
| A page | `FcPage`: `slivers` for what scrolls, `child` for what scrolls by itself, `bottom` for a button that stays |
| Groups of rows, on a page with `grouped: true` | `FcSection`, or `FcSliverSection` for more than a dozen, with `FcRow`, `FcSwitchRow`, `FcCheckRow`, `FcFieldRow`, `FcButtonRow`, and `FcRowSurface` around something of your own |
| Rows without a group, such as chats | `FcPlainRow` |
| Buttons | `FcButton`, `FcIconButton`; one `FcButtonKind.primary` on a page |
| A choice | `FcChoice` for two to four, `FcCheckRow.single` for more, with `detail` for a button that tells more about one, `FcMenu` for actions |
| A question that stops everything | `showFcConfirm`, `showFcPrompt`; `showFcNotice` for news that need no answer |
| A task beside the page; nothing there; something wrong | `showFcSheet`; `FcEmpty`; `FcBanner` |
| A chat | `FcTranscript` with `FcReply`, `FcUserBubble`, `FcWork` and the cards; `FcComposer` |

## Colors, type and space

`context.colors`, `context.type`, `context.fc.motion` and `FcSpace` have every value. A
number or a color of your own is a mistake. `context.fc.target` is the least size of
something that takes a touch. `FcTone.needsYou` is only for what waits for the user.

## So that everyone can use it

The components do most of it. What is left to a screen:

- **Large text.** Rows, titles, headings and hints find room by themselves; `maxLines`
  of a row counts in the usual size. For a layout of your own ask `hasLargeText(context)`
  and put below each other what stood side by side, `linesFor` and `symbolSize` for the
  rest. Nothing may have a fixed height that contains text.
- **Screen readers.** `label` of an icon button is what is read. A picture that only
  repeats words is excluded. What belongs together is one stop: `MergeSemantics` around
  `Semantics(container: true)`, not inside of it, or the stop has no name.
- **Touch.** Give something small a larger place, not a larger look. Two targets do not
  overlap.
- **Keys.** Use `TappableSurface` instead of a `GestureDetector`: it can be reached with
  Tab, shows that, and takes Enter and Space.
- **Both directions.** `EdgeInsetsDirectional`, `AlignmentDirectional`. Text that somebody
  wrote is a `NaturalText`; a longer text of the app that is not in a component is a
  `WholeWords`, which ends its lines where Korean, Japanese and Chinese expect it.
- **Motion.** Durations come from `context.fc.motion.duration(...)`, which is zero when
  the user wants none.

## Tests and pictures

With `package:fc_design/testing.dart`:

- `tester.pumpFc(widget, look: look)` shows a component, `pumpFcApp(home: page)` a page,
  with any `FcLook`: platform, dark, size, `textScale`, direction and more.
- `tester.findObstacles(target: 48)` lists what is too small to touch, has no name, or
  tears a word apart. `tester.findFaintText()` measures the contrast in the pixels.
- `tester.shoot('area/name')` writes a picture to `build/shots`. Look at it.
