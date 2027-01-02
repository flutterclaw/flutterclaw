import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/src/tools/pipeline/arguments.dart';
import 'package:test/test.dart';

void main() {
  CheckedArguments check(
    JsonMap property, {
    bool isRequired = false,
    JsonMap rest = const {},
  }) => checkArguments(
    {'x': null},
    {
      'type': 'object',
      'properties': {'x': property},
      if (isRequired) 'required': ['x'],
      ...rest,
    },
  );

  group('a null stays', () {
    const text = {'type': 'string'};
    const nothing = {'type': 'null'};
    const definitions = {
      r'$defs': {
        'Name': {
          'anyOf': [text, nothing],
        },
        'Id': text,
        'Loop': {r'$ref': '#/\$defs/Loop'},
      },
    };
    for (final (why, property) in <(String, JsonMap)>[
      (
        'for a list of types',
        {
          'type': ['string', 'null'],
        },
      ),
      (
        'for anyOf',
        {
          'anyOf': [text, nothing],
        },
      ),
      (
        'for oneOf inside anyOf',
        {
          'anyOf': [
            text,
            {
              'oneOf': [nothing],
            },
          ],
        },
      ),
      ('for nullable', {'type': 'string', 'nullable': true}),
      (
        'for an enum with it',
        {
          'type': 'string',
          'enum': ['a', null],
        },
      ),
      ('for const', {'const': null}),
      ('where anything goes', {'description': 'Any value'}),
      ('for a definition that allows it', {r'$ref': r'#/$defs/Name'}),
      ('for a definition nobody can find', {r'$ref': 'https://x.test/a'}),
      ('for a definition that is itself', {r'$ref': r'#/$defs/Loop'}),
    ]) {
      test(why, () {
        for (final isRequired in [false, true]) {
          final checked = check(
            property,
            isRequired: isRequired,
            rest: definitions,
          );
          expect(checked.problem, isNull);
          expect(checked.arguments, {'x': null});
        }
      });
    }

    test('without looking at a definition again and again', () {
      JsonMap named(int i) => {r'$ref': '#/\$defs/d$i'};
      final watch = Stopwatch()..start();
      final checked = check(
        named(0),
        rest: {
          r'$defs': {
            for (var i = 0; i < 20; i++)
              'd$i': {'allOf': List.filled(50, named(i + 1))},
          },
        },
      );
      expect(checked.arguments, {'x': null});
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('for a name of its own where the schema allows others', () {
      for (final schema in <JsonMap>[
        {'type': 'object'},
        {
          'properties': {'a': text},
          'additionalProperties': true,
        },
        {
          'properties': {'a': text},
          'additionalProperties': {
            'type': ['string', 'null'],
          },
        },
      ]) {
        expect(checkArguments({'x': null}, schema).arguments, {'x': null});
      }
    });
  });

  group('a null counts as nothing', () {
    for (final (why, property) in <(String, JsonMap)>[
      ('for a text', {'type': 'string'}),
      (
        'for a choice without it',
        {
          'type': 'string',
          'enum': ['a', 'b'],
        },
      ),
      (
        'for an enum without a type',
        {
          'enum': ['a', 'b'],
        },
      ),
      (
        'for anyOf without it',
        {
          'anyOf': [
            {'type': 'string'},
            {'type': 'integer'},
          ],
        },
      ),
      (
        'for a definition without it',
        {
          'allOf': [
            {r'$ref': r'#/$defs/Id'},
          ],
        },
      ),
    ]) {
      test(why, () {
        const rest = {
          r'$defs': {
            'Id': {'type': 'string'},
          },
        };
        expect(check(property, rest: rest).arguments, isEmpty);
        expect(
          check(property, isRequired: true, rest: rest).problem,
          contains('"x" is missing'),
        );
      });
    }

    test('for a name the tool does not have', () {
      const schema = {
        'properties': {
          'a': {'type': 'string'},
        },
      };
      expect(checkArguments({'x': null}, schema).arguments, isEmpty);
    });
  });

  group('a blank text', () {
    const number = {'type': 'integer'};
    const choice = {
      'type': 'string',
      'enum': ['web', 'images'],
    };
    CheckedArguments blank(
      JsonMap property, {
      bool isRequired = false,
      String text = '',
    }) => checkArguments(
      {'x': text},
      {
        'properties': {'x': property},
        if (isRequired) 'required': ['x'],
      },
    );

    test('counts as nothing for an optional argument that is no text', () {
      for (final property in const [
        number,
        choice,
        {'type': 'boolean'},
        {'type': 'object'},
        {
          'type': 'array',
          'items': {'type': 'string'},
        },
      ]) {
        final checked = blank(property, text: ' ');
        expect(checked.problem, isNull, reason: '$property');
        expect(checked.arguments, isEmpty, reason: '$property');
      }
    });

    test('stays where it is a value', () {
      for (final property in const [
        {'type': 'string'},
        {
          'enum': ['', 'a'],
        },
        {
          'anyOf': [number, choice],
        },
      ]) {
        expect(blank(property).arguments, {'x': ''}, reason: '$property');
      }
    });

    test('is a problem for a required argument', () {
      expect(blank(number, isRequired: true).problem, contains('an integer'));
      expect(blank(choice, isRequired: true).problem, contains('one of web'));
    });

    test('is a problem where it could also mean to remove something', () {
      for (final property in const [
        {
          'type': ['integer', 'null'],
        },
        {'type': 'integer', 'nullable': true},
        {
          'type': ['string', 'null'],
          'enum': ['a', null],
        },
      ]) {
        expect(blank(property).problem, isNotNull, reason: '$property');
      }
    });
  });
}
