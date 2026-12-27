import 'package:fc_core/fc_core.dart';

/// Short ways to write the schemas of arguments, with plain types that every
/// provider accepts.
JsonMap schema(JsonMap properties, {List<String> required = const []}) => {
  'type': 'object',
  'properties': properties,
  if (required.isNotEmpty) 'required': required,
};

JsonMap action(List<String> actions) => {'type': 'string', 'enum': actions};

JsonMap string([String? description]) =>
    withoutNulls({'type': 'string', 'description': description});

JsonMap integer([String? description]) =>
    withoutNulls({'type': 'integer', 'description': description});

JsonMap number([String? description]) =>
    withoutNulls({'type': 'number', 'description': description});

JsonMap boolean([String? description]) =>
    withoutNulls({'type': 'boolean', 'description': description});

JsonMap choice(List<String> values, [String? description]) => withoutNulls({
  'type': 'string',
  'enum': values,
  'description': description,
});

JsonMap array(JsonMap items, [String? description]) =>
    withoutNulls({'type': 'array', 'items': items, 'description': description});
