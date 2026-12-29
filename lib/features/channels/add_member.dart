import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/transfer_parts.dart';
import '../../words/words.dart';
import 'member_ids.dart';

/// Asks for the id of somebody or of a group, says where to find it, and checks
/// it. [known] are there already.
Future<String?> showAddMember(
  BuildContext context, {
  required String messenger,
  required Member member,
  required String title,
  required Iterable<String> known,
}) => showFcSheet<String>(
  context,
  title: title,
  builder: (_) =>
      _AddMember(messenger: messenger, member: member, known: known.toSet()),
);

class _AddMember extends StatefulWidget {
  const _AddMember({
    required this.messenger,
    required this.member,
    required this.known,
  });

  final String messenger;
  final Member member;
  final Set<String> known;

  @override
  State<_AddMember> createState() => _AddMemberState();
}

class _AddMemberState extends State<_AddMember> {
  final _text = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _add() {
    final words = context.words;
    final id = memberId(widget.messenger, widget.member, _text.text);
    if (id != null && !widget.known.contains(id)) {
      return Navigator.pop(context, id);
    }
    setState(
      () => _problem = id == null
          ? words._notMember(widget.messenger, widget.member)
          : words.channelsAlready,
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final (label, example, where) = words._memberField(
      widget.messenger,
      widget.member,
    );
    return TransferBody(
      children: [
        if (where != null) TransferNote(where),
        FcTextField(
          controller: _text,
          label: label,
          hint: example,
          error: _problem,
          autofocus: true,
          autocorrect: false,
          pasteButton: true,
          keyboardType:
              widget.member == Member.person &&
                  const {'signal', 'whatsapp'}.contains(widget.messenger)
              ? TextInputType.phone
              : null,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_problem != null) setState(() => _problem = null);
          },
          onSubmitted: (_) => _add(),
        ),
        ValueListenableBuilder(
          valueListenable: _text,
          builder: (context, text, _) => FcButton(
            label: words.channelsAddNow,
            size: FcButtonSize.large,
            expand: true,
            onPressed: text.text.trim().isEmpty ? null : _add,
          ),
        ),
      ],
    );
  }
}

extension on Words {
  /// The label of the field, an example, and where to find what goes into it.
  (String, String?, String?) _memberField(String messenger, Member member) =>
      switch ((messenger, member)) {
        ('telegram', Member.person) => (
          channelsIdUser,
          '123456789',
          channelsFindTelegram,
        ),
        ('telegram', Member.group) => (
          channelsIdGroupTelegram,
          't.me/c/1234567890/12',
          channelsFindTelegramGroup,
        ),
        ('discord', Member.person) => (
          channelsIdUser,
          '123456789012345678',
          channelsFindDiscord,
        ),
        ('discord', Member.group) => (
          channelsIdGroupLink,
          null,
          channelsFindDiscordGroup,
        ),
        ('slack', Member.person) => (
          channelsIdMember,
          'U012AB3CD',
          channelsFindSlack,
        ),
        ('slack', Member.group) => (
          channelsIdGroupLink,
          null,
          channelsFindSlackGroup,
        ),
        ('signal', Member.person) => (
          channelsIdPhone,
          '+1 202 555 0100',
          channelsFindSignal,
        ),
        ('signal', Member.group) => (
          channelsIdGroup,
          'group.…',
          channelsFindSignalGroup,
        ),
        ('whatsapp', Member.person) => (
          channelsIdPhone,
          '+1 202 555 0100',
          channelsFindWhatsapp,
        ),
        ('whatsapp', Member.group) => (
          channelsIdGroup,
          '…@g.us',
          channelsFindWhatsappGroup,
        ),
        _ => (channelsIdOther, null, null),
      };

  String _notMember(String messenger, Member member) =>
      switch ((messenger, member)) {
        ('telegram', Member.person) => channelsNotTelegramPerson,
        ('telegram', Member.group) => channelsNotTelegramGroup,
        ('discord', Member.person) => channelsNotDiscordPerson,
        ('discord', Member.group) => channelsNotDiscordGroup,
        ('slack', Member.person) => channelsNotSlackPerson,
        ('slack', Member.group) => channelsNotSlackGroup,
        ('signal' || 'whatsapp', Member.person) => channelsNotNumber,
        ('signal', Member.group) => channelsNotSignalGroup,
        ('whatsapp', Member.group) => channelsNotWhatsappGroup,
        _ => channelsNotId,
      };
}
