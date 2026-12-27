import 'package:path/path.dart' as p;

import 'xml_reader.dart';
import 'zip_parts.dart';

/// Which part an id in [part] of an Office file stands for. Links to outside
/// are left out.
Map<String, ({String target, String type})> relationsOf(
  ZipParts zip,
  String part,
) {
  final folder = p.posix.dirname(part);
  final name = p.posix.basename(part);
  final source = zip.text(
    p.posix.normalize(p.posix.join(folder, '_rels', '$name.rels')),
  );
  return {
    if (source != null)
      for (final event in readXml(source))
        if (event is XmlOpen &&
            event.name == 'Relationship' &&
            event['TargetMode'] != 'External')
          if ((event['Id'], event['Target']) case (final id?, final target?))
            id: (
              target: target.startsWith('/')
                  ? target.substring(1)
                  : p.posix.normalize(p.posix.join(folder, target)),
              type: (event['Type'] ?? '').split('/').last,
            ),
  };
}

/// The part an Office file begins with.
String mainPartOf(ZipParts zip, {required String fallback}) =>
    relationsOf(zip, '').values
        .where((relation) => relation.type == 'officeDocument')
        .map((relation) => relation.target)
        .where(zip.has)
        .firstOrNull ??
    fallback;
