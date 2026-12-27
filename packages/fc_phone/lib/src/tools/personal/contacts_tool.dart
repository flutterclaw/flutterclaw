import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'contact_fields.dart';

/// The address book.
final class ContactsTool extends PhoneTool {
  const ContactsTool();

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.contacts)) return null;
    final refusal = refusalOf(phone, PhoneAbility.contacts);
    final labeled = array({
      'type': 'object',
      'properties': {'value': string(), 'label': string()},
    });
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      actionRisks: const {
        'search': ToolRisk.readPrivate,
        'read': ToolRisk.readPrivate,
        'create': ToolRisk.write,
        'update': ToolRisk.write,
      },
      descriptor: ToolDescriptor(
        name: 'contacts',
        toolset: 'personal',
        risk: ToolRisk.write,
        hasUntrustedOutput: true,
        description:
            'The contacts of this phone. search finds by name, company, '
            'number or address; read returns all of one. update changes what '
            'you give: an empty value removes a field and a list replaces the '
            'present one, so read first.',
        parameters: schema(
          {
            'action': action(const ['search', 'read', 'create', 'update']),
            'query': string('search'),
            'limit': integer('search: default 5'),
            'id': string('read, update'),
            'given_name': string(),
            'family_name': string(),
            'company': string(),
            'job_title': string(),
            'phones': labeled,
            'emails': labeled,
            'addresses': labeled,
            'birthday': string('YYYY-MM-DD or --MM-DD'),
            'notes': string(),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', const [
      'search',
      'read',
      'create',
      'update',
    ]);
    await request.need(PhoneAbility.contacts);
    final book = request.phone.contacts;
    switch (action) {
      case 'search':
        final query = args.require('query', max: 200);
        final limit = args.integer('limit', min: 1, max: 20) ?? 5;
        final found = await request.wait(book.search(query, limit: limit));
        return answer({
          'contacts': [
            for (final contact in found.take(limit))
              contactJson(contact, isFull: false),
          ],
        }, summary: '${found.length} contacts');
      case 'read':
        final contact = await _existing(request);
        return answer({
          'contact': contactJson(contact, isFull: true),
        }, summary: 'Contact');
      case 'create':
        final draft = contactDraft(args);
        if (draft.givenName == null &&
            draft.familyName == null &&
            draft.company == null) {
          throw const PhoneToolError('A contact needs a name or a company.');
        }
        final contact = await request.wait(book.create(draft));
        return answer({
          'created': contactJson(contact, isFull: true),
        }, summary: 'Contact created');
      default:
        final old = await _existing(request);
        final changes = contactDraft(args, isChange: true);
        if (isEmptyDraft(changes)) {
          throw const PhoneToolError('Say what to change.');
        }
        final contact = await request.wait(book.update(old.id, changes));
        return answer({
          'updated': contactJson(contact, isFull: true),
        }, summary: 'Contact changed');
    }
  }

  Future<PhoneContact> _existing(ToolRequest request) async {
    final id = request.arguments.require('id', max: 500);
    final reading = request.phone.contacts.read(id);
    final contact = await request.wait(reading);
    return contact ??
        (throw const PhoneToolError(
          'There is no contact with that id. Search again.',
        ));
  }
}
