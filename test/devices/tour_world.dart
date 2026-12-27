import '../support/app_harness.dart';

/// What the tour shows: the sample life, or a phone just out of the store, and
/// the place where it begins.
(TestApp, Place) tourWorld({required bool isNew, required bool isAndroid}) =>
    isNew
    ? (
        TestApp(
          preferences: const {},
          isAndroid: isAndroid,
          thisPhone: FakeThisPhone(
            agents: [agentNamed('FlutterClaw', emoji: '')],
            accounts: [
              for (final account in sampleAccounts)
                accountNamed(account.id, account.name, isConnected: false),
            ],
          ),
        ),
        const Place(covers: [WelcomeCover()]),
      )
    : (
        TestApp(isAndroid: isAndroid)
          ..fillWithSamples()
          ..addCode(),
        const Place(),
      );

extension on TestApp {
  /// No sample chat has much code.
  void addCode() {
    machine.addChat(
      chatId: 'code',
      title: 'Sort photos by month',
      lastActiveAt: now.subtract(const Duration(hours: 2)),
      items: [
        UserMessage(
          id: 'u1',
          at: now.subtract(const Duration(hours: 2)),
          text: 'Write me a script that sorts photos into a folder per month.',
          canEdit: true,
        ),
        AgentReply(
          id: 'a1',
          at: now.subtract(const Duration(hours: 2)),
          text: _code,
        ),
      ],
    );
  }
}

const _code = '''
This one moves every photo into a folder with the month in its name, such as `2026-03`:

```python
from datetime import datetime
from pathlib import Path

photos = Path.home() / "Pictures"

for photo in photos.glob("*.jpg"):
    taken = datetime.fromtimestamp(photo.stat().st_mtime)
    folder = photos / taken.strftime("%Y-%m")
    folder.mkdir(exist_ok=True)
    photo.rename(folder / photo.name)  # stays on the same disk
```

- It looks at the **date of the file**, not at the date inside of the photo.
- Nothing is overwritten as long as no two photos have the same name.
''';
