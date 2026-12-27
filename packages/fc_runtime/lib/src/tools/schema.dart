import 'package:fc_core/fc_core.dart';

/// Short ways to write the JSON schemas of tool arguments. All results can be
/// sent to any provider: plain types, no `$ref`, no `anyOf`.
JsonMap schema(JsonMap properties, {List<String> required = const []}) => {
  'type': 'object',
  'properties': properties,
  if (required.isNotEmpty) 'required': required,
};

JsonMap text([String? description, String? fallback]) => withoutNulls({
  'type': 'string',
  'description': description,
  'default': fallback,
});

JsonMap integer(String description, {int? min, int? max, int? fallback}) =>
    withoutNulls({
      'type': 'integer',
      'description': description,
      'minimum': min,
      'maximum': max,
      'default': fallback,
    });

JsonMap flag(String description, {bool? fallback}) => withoutNulls({
  'type': 'boolean',
  'description': description,
  'default': fallback,
});

JsonMap oneOf(List<String> values, String description, {String? fallback}) =>
    withoutNulls({
      'type': 'string',
      'enum': values,
      'description': description,
      'default': fallback,
    });

JsonMap list(JsonMap items, String? description, {int? min, int? max}) =>
    withoutNulls({
      'type': 'array',
      'items': items,
      'description': description,
      'minItems': min,
      'maxItems': max,
    });

JsonMap object(
  JsonMap properties, {
  List<String> required = const [],
  String? description,
}) => withoutNulls({
  ...schema(properties, required: required),
  'description': description,
});
