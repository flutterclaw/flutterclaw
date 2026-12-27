/// Texts that models really write.
const technicalAnswer = r'''
You can stream the reply with a `StreamController` and only rebuild the last block. Here is the short version, then the details.

## Why it is slow today

Every token creates a *new* list, and the whole page is parsed again. With **10,290 characters** in 171 steps that took **750 ms**; parsing only the open block took **14 ms**.

1. Split the text at blank lines outside of code.
2. Freeze what is complete:
   - keep the parsed blocks,
   - reuse their widgets.
3. Parse only the end.

```dart
/// Lives outside of the message list.
class StreamTail extends ChangeNotifier {
  final _buffer = StringBuffer();
  bool _queued = false;

  void add(String delta, {Duration pace = const Duration(milliseconds: 100)}) {
    _buffer.write(delta); // O(1)
    if (_queued) return;
    _queued = true;
    Timer(pace, () {
      _queued = false;
      notifyListeners();
    });
  }
}
```

### Measured

| Approach | Total | Worst step |
|---|--:|--:|
| Parse everything | 750 ms | 15 ms |
| Parse the open block | 14 ms | 0.4 ms |
| Same, with frozen layout and one repaint boundary | 11 ms | 0.3 ms |

> The numbers come from a debug build. On a phone in release mode both are about five times faster.

- [x] Split at safe boundaries
- [x] Freeze finished blocks
- [ ] Measure on a slow phone

See the [Flutter docs on performance](https://docs.flutter.dev/perf) or run `flutter run --profile`. The cost per step is $O(n)$ before and $O(1)$ after:

$$
T = \sum_{i=1}^{k} \frac{c \cdot n_i}{f}
$$
''';

const markdownZoo = r'''
# First heading
## Second heading
### Third heading
#### Fourth heading

Text with **bold**, *italic*, ***both***, ~~gone~~, `inline code that is long enough to wrap over the end of a line`, H<sub>2</sub>O, x<sup>2</sup>, a <kbd>Ctrl</kbd> key and a line<br>break. Plain link: https://flutterclaw.ai/docs and a mail: ana@example.com. Costs $5 and $6.

9. ninth item
10. tenth item that is long enough to continue on a second line, where it must align with the text above
    1. nested number
       - deeper bullet with `code`

       A paragraph inside of the item.
11. eleventh

- Bullet

- Loose bullet with a quote

  > Quoted inside of a list

---

> [!TIP]
> A tip of the kind GitHub has.

![A chart of the week](https://example.com/chart.png)

| Left | Center | Right | A column with a long title | Another one | And one more |
|:--|:-:|--:|---|---|---|
| a | b | 1 | Some longer text that wraps | x | y |
| `code` | **bold** | 20 | z | [link](https://a.b) | y |

A note[^1].

[^1]: The text of the note.
''';

const arabicAnswer = '''
## خطة اليوم

لديك **ثلاثة مواعيد** اليوم، وأول موعد الساعة 9:30 مع سارة.

1. اجتماع الفريق في الساعة 9:30
2. غداء مع Ana في مطعم **Sol**
3. مكالمة مع Studio Mac الساعة 16:00

> تذكّر أن تأخذ المظلة، فالمطر متوقع بعد الظهر.

```bash
flutter run --release
```

This paragraph is in English and stays left to right.
''';
