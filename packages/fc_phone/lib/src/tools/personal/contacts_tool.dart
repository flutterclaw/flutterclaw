import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'contact_fields.dart';

/// The address book.
final class ContactsTool extends PhoneTool {
  const ContactsTool();

  static const List<String> _actions = ['search', 'read', 'create', 'update'];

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
      actions: const {
        'search': HostAction(isParallelSafe: true),
        'read': HostAction(isParallelSafe: true),
      },
      isOwnerOnly: true,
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
            'action': action(_actions),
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
    final action = args.choice('action', _actions);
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
          'note': request.seesOnlyPart(PhoneAbility.contacts)
              ? 'The user shares only some contacts with the app. There can be '
                    'others.'
              : null,
        }, summary: request.say('Found: {count}', {'count': found.length}));
      case 'read':
        final contact = await _existing(request);
        return answer({'contact': contactJson(contact, isFull: true)});
      case 'create':
        final draft = contactDraft(args);
        if (draft.givenName == null &&
            draft.familyName == null &&
            draft.company == null) {
          throw const PhoneToolError('A contact needs a name or a company.');
        }
        final contact = await request.wait(book.create(draft));
        return answer({'created': contactJson(contact, isFull: true)});
      default:
        final old = await _existing(request);
        final changes = contactDraft(args, isChange: true);
        if (isEmptyDraft(changes)) {
          throw const PhoneToolError('Say what to change.');
        }
        final contact = await request.wait(book.update(old.id, changes));
        return answer({'updated': contactJson(contact, isFull: true)});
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

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions);
    final say = request.say;
    final reading = (scope: 'read', label: say('looking in your contacts'));
    if (action == 'search') {
      return card(
        say,
        say('Search your contacts'),
        operation: action,
        explanation: say(
          'It sees the names, numbers and addresses that match.',
        ),
        lines: [quoted(args.require('query', max: 200))],
        always: reading,
      );
    }
    if (action == 'create') {
      final draft = contactDraft(args);
      return card(
        say,
        say('Add a contact'),
        operation: action,
        explanation: say('It adds this contact to your address book.'),
        lines: contactLines(say, draft, null),
        canBeUndone: true,
        always: (scope: 'create', label: say('adding contacts')),
      );
    }
    final id = args.require('id', max: 500);
    final contact = await request.find(
      PhoneAbility.contacts,
      () => request.phone.contacts.read(id),
    );
    final name = contact == null
        ? say('A contact that was not found')
        : quoted(contact.name);
    if (action == 'read') {
      return card(
        say,
        say('See a contact'),
        operation: action,
        explanation: contact == null
            ? unknownToPhone(say)
            : say('It sees everything in this contact, also your notes.'),
        lines: [name],
        always: reading,
      );
    }
    return card(
      say,
      say('Change a contact'),
      operation: action,
      explanation: contact == null
          ? unknownToPhone(say)
          : say('It changes this contact in your address book.'),
      lines: [
        name,
        ...contactLines(say, contactDraft(args, isChange: true), contact),
      ],
      // A number that is swapped unseen sends messages to somebody else.
      always: contact == null
          ? null
          : (
              scope: 'update $id',
              label: say('changing the contact {name}', {'name': name}),
            ),
    );
  }
}
