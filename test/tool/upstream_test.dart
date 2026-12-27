import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/upstream/contract.dart';
import '../../tool/upstream/fixtures.dart';

void main() {
  group('Hermes', () {
    String contract({
      Object? params = const {'type': 'object'},
      Object? result = const {'type': 'object'},
      Map<String, Object?> schemas = const {},
      List<Object?> events = const [],
    }) => jsonEncode({
      'methods': [
        {
          'name': 'prompt.submit',
          'summary': 'Send a turn.',
          'params': [
            {'name': 'params', 'schema': params},
          ],
          'result': {'name': 'result', 'schema': result},
        },
      ],
      'x-notifications': events,
      'components': {'schemas': schemas},
    });

    List<String> lines(String before, String after) => [
      for (final change in compare(hermesEntries(before), hermesEntries(after)))
        ...change.lines,
    ];

    Map<String, Object?> object(
      Map<String, Object?> properties, {
      List<String> required = const [],
    }) => {'type': 'object', 'properties': properties, 'required': required};

    test('names each part that differs, with its type', () {
      expect(
        lines(
          contract(
            params: object(
              {
                'text': {'type': 'string'},
                'cwd': {'type': 'string'},
              },
              required: ['text'],
            ),
          ),
          contract(
            params: object(
              {
                'text': {
                  'type': ['string', 'null'],
                },
                'mode': {
                  'enum': ['queue', 'steer'],
                },
              },
              required: ['mode'],
            ),
          ),
        ),
        [
          '- params.cwd: string, optional',
          '+ params.mode: "queue" | "steer", required',
          '~ params.text: string, required → null | string, optional',
        ],
      );
    });

    test('follows references, also those that lead back to themselves', () {
      Map<String, Object?> schemas(String type) => {
        'Node': object({
          'name': {'type': type},
          'children': {
            'type': 'array',
            'items': {r'$ref': '#/components/schemas/Node'},
          },
        }),
      };
      const reference = {r'$ref': '#/components/schemas/Node'};
      expect(
        lines(
          contract(result: reference, schemas: schemas('string')),
          contract(result: reference, schemas: schemas('integer')),
        ),
        ['~ result.name: string, optional → integer, optional'],
      );
    });

    test('of something new with parts of its own names only the whole', () {
      expect(
        lines(
          contract(),
          contract(
            result: object({
              'usage': {
                'anyOf': [
                  object({
                    'tokens': {'type': 'integer'},
                  }),
                  {'type': 'null'},
                ],
              },
            }),
          ),
        ),
        ['+ result.usage: null | object, optional'],
      );
    });

    test('sees what is inside of a choice', () {
      Map<String, Object?> choice(String type) => object({
        'usage': {
          'anyOf': [
            object({
              'tokens': {'type': type},
            }),
            {'type': 'null'},
          ],
        },
      });
      expect(
        lines(
          contract(result: choice('integer')),
          contract(result: choice('number')),
        ),
        ['~ result.usage.tokens: integer, optional → number, optional'],
      );
    });

    test('tells new and lost names apart from changed ones', () {
      final before = hermesEntries(contract());
      final after = hermesEntries(
        contract(
          events: [
            {'name': 'session.title', 'summary': 'A new title.'},
          ],
        ),
      );
      final added = compare(before, after).single;
      expect((added.entry.kind, added.entry.name), ('event', 'session.title'));
      expect(added.entry.summary, 'A new title.');
      expect(added.isNew, isTrue);

      final lost = compare(after, before).single;
      expect(lost.isNew, isFalse);
      expect(lost.lines, ['is gone']);
    });
  });

  test('the schemas for our tests hold what they refer to, without texts', () {
    const text = {'type': 'string', 'title': 'Title', 'description': 'Long.'};
    final fixtures = ContractFixtures(
      jsonEncode({
        'methods': [
          for (final name in ['session.list', 'billing.state'])
            {
              'name': name,
              'params': [
                {'schema': <String, Object?>{}},
              ],
              'result': {
                'schema': {r'$ref': '#/components/schemas/List'},
              },
            },
        ],
        'components': {
          'schemas': {
            'List': {
              'type': 'object',
              'title': 'List',
              'properties': {
                // A field that is called like a piece of documentation.
                'title': text,
                'rows': {
                  'type': 'array',
                  'items': {r'$ref': '#/components/schemas/Row'},
                },
              },
            },
            'Row': {
              'type': 'object',
              'properties': {'id': text},
            },
            'Unused': text,
          },
        },
      }),
    );
    expect(fixtures.forClient((name) => name == 'session.list')['legacy'], {
      'session.list': {
        'params': <String, Object?>{},
        'result': {
          r'$defs': {
            'Row': {
              'type': 'object',
              'properties': {
                'id': {'type': 'string'},
              },
            },
          },
          'type': 'object',
          'properties': {
            'title': {'type': 'string'},
            'rows': {
              'type': 'array',
              'items': {r'$ref': r'#/$defs/Row'},
            },
          },
        },
      },
    });
    final catalog = fixtures.forCatalog({
      'results': {'session.list': <String, Object?>{}},
    });
    expect(catalog['methods'], ['billing.state', 'session.list']);
    expect((catalog['schemas']! as Map).keys, ['List', 'Row']);
  });

  group('OpenClaw', () {
    const source = '''
export const PROTOCOL_VERSION = 4 as const;
export const MIN_NODE_PROTOCOL_VERSION = 3 as const;
export const SPECS = [
  ["health", "health", "operator.read", "<=2026.7"],
  ["exec.approval.get", null, "operator.approvals", "<=2026.7"],
  [
    "openclawId.membership",
    "openclaw-id",
    "operator.sessions.read",
    "2026.12",
    CONTROL_PLANE_WRITE,
  ],
];
export const GATEWAY_EVENTS = [
  "connect.challenge",
  GATEWAY_EVENT_ID_PEOPLE_CHANGED,
  "chat",
];
''';

    test('reads versions, methods and events from the sources', () {
      expect(
        [
          for (final entry in openClawEntries(source))
            '${entry.kind} ${entry.name} ${entry.fields.values.join()}'.trim(),
        ],
        [
          'constant PROTOCOL_VERSION 4',
          'constant MIN_NODE_PROTOCOL_VERSION 3',
          'method health operator.read',
          'method exec.approval.get operator.approvals',
          'method openclawId.membership operator.sessions.read',
          'event connect.challenge',
          'event GATEWAY_EVENT_ID_PEOPLE_CHANGED',
          'event chat',
        ],
      );
    });

    test('sees a new protocol version and a method that needs more', () {
      final after = source
          .replaceFirst('VERSION = 4', 'VERSION = 5')
          .replaceFirst('"operator.read"', '"operator.admin"');
      expect(
        [
          for (final Change(:entry, :lines) in compare(
            openClawEntries(source),
            openClawEntries(after),
          ))
            (entry.name, lines.single),
        ],
        [
          ('PROTOCOL_VERSION', '~ value: 4 → 5'),
          ('health', '~ scope: operator.read → operator.admin'),
        ],
      );
    });
  });
}
