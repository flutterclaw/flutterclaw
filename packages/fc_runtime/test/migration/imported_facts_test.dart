import 'package:fc_runtime/src/migration/imported_facts.dart';
import 'package:fc_runtime/src/migration/memory_import.dart';
import 'package:fc_runtime/src/migration/memory_limit.dart';
import 'package:test/test.dart';

void main() {
  test('facts come out of their file as they went in', () {
    final facts = {
      MemoryLimit.memory: memoryEntriesOf('''
# Memory

- Sam has a cat
  called Tom

## Snippets
```bash
backup.sh --all

# MEMORY and more
rsync -a notes/ nas:notes/
```

```
one

two
```
The end: ```inline``` is not code of several lines.

A paragraph
of two lines.
'''),
      MemoryLimit.user: ['Name: Sam', 'Lives in Berlin'],
    };
    expect(facts[MemoryLimit.memory], hasLength(4));
    expect(factsInText(textOfFacts(facts)), facts);
  });

  test('a title without facts is left out', () {
    expect(textOfFacts({MemoryLimit.memory: [], MemoryLimit.user: []}), '');
    expect(
      textOfFacts({
        MemoryLimit.memory: [],
        MemoryLimit.user: ['Name: Sam'],
      }),
      '# USER.md\n\nName: Sam',
    );
  });

  test('code that never ends stops at the next document', () {
    expect(
      factsInText('# MEMORY.md\n\n```\nopen\n\nstill\n\n# USER.md\n\nSam'),
      {
        MemoryLimit.memory: ['```\nopen\n\nstill'],
        MemoryLimit.user: ['Sam'],
      },
    );
  });
}
