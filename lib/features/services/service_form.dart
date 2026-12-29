import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/address.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'draft_fields.dart';
import 'linux_first.dart';
import 'service_actions.dart' show serviceNow;
import 'service_draft.dart';
import 'service_words.dart';

/// Asks for a service, connects it and opens its page.
Future<void> addService(BuildContext context) async {
  var added = const <String>[];
  await showFcSheet<void>(
    context,
    title: context.words.servicesAdd,
    initial: 0.9,
    builder: (context) => _ServiceForm(onAdded: (names) => added = names),
  );
  // Of several, the list shows how they are doing.
  if (added case [final name] when context.mounted) {
    context.open(ServiceSpot(name));
  }
}

/// Changes the name of [service], where it is or what it is, and its keys.
Future<void> editService(BuildContext context, McpServer service) =>
    showFcSheet<void>(
      context,
      title: context.words.servicesEdit,
      initial: 0.9,
      builder: (context) => _ServiceForm(before: service),
    );

class _ServiceForm extends ConsumerStatefulWidget {
  const _ServiceForm({this.before, this.onAdded});

  /// The service that is being changed. Null for new ones.
  final McpServer? before;
  final ValueChanged<List<String>>? onAdded;

  @override
  ConsumerState<_ServiceForm> createState() => _ServiceFormState();
}

class _ServiceFormState extends ConsumerState<_ServiceForm> with Acting {
  late final McpServer? _before = widget.before;
  late final String _stored = _before?.program?.line ?? '${_before?.url ?? ''}';
  late final _text = TextEditingController(text: _stored);
  late final List<ServiceDraft> _drafts = [ServiceDraft(_before)];
  McpPaste _paste = McpPaste.read('');
  Trouble? _trouble;

  /// What was sent when [_trouble] came.
  List<String> _sent = const [];

  /// Those that were added before one of them did not work.
  final List<String> _added = [];

  @override
  void initState() {
    super.initState();
    _read(_stored);
  }

  @override
  void dispose() {
    _text.dispose();
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  void _read(String text) {
    final before = _before;
    if (before != null && text.trim() == _stored) {
      _paste = McpPaste.read('');
      _drafts.single.follow(
        McpWish(url: before.url?.toString(), program: before.program),
      );
      return;
    }
    _paste = McpPaste.read(text, known: before?.program?.variables ?? const {});
    // What was typed so far stays while a quote is still open.
    if (!_isReadable) return;
    // An address is one service from the first letter on.
    final wishes = _paste.wishes.isEmpty
        ? [McpWish(url: _paste.isAddress ? text : null)]
        : _paste.wishes;
    while (_drafts.length > wishes.length) {
      _drafts.removeLast().dispose();
    }
    while (_drafts.length < wishes.length) {
      _drafts.add(ServiceDraft());
    }
    for (final (index, wish) in wishes.indexed) {
      _drafts[index].follow(wish);
    }
  }

  bool get _isReadable =>
      _paste.problem == null && (_before == null || _paste.wishes.length <= 1);

  void _onText(String text) => setState(() {
    _trouble = null;
    _read(text);
  });

  void _onChanged() => setState(() => _trouble = null);

  List<McpServer> get _others => [
    for (final service in ref.read(thisPhoneProvider).services.all.value)
      if (service.name != _before?.name) service,
  ];

  List<ServiceDraft> get _wanted => _drafts.length == 1
      ? _drafts
      : [
          for (final draft in _drafts)
            if (draft.isWanted && draft.isComplete) draft,
        ];

  /// The name for each of the wanted, or null for one that is taken.
  Map<ServiceDraft, String?> get _names {
    final others = _others;
    if (_before case final before?) {
      final typed = _drafts.single.name.text.trim().toLowerCase();
      final isTaken = others.any(
        (other) => context.words.serviceName(other).toLowerCase() == typed,
      );
      return {_drafts.single: isTaken ? null : before.name};
    }
    final taken = {for (final other in others) other.name};
    final names = <ServiceDraft, String?>{};
    for (final draft in _wanted) {
      final id = draft.idAmong(taken);
      names[draft] = taken.add(id) ? id : null;
    }
    return names;
  }

  Future<void> _add() async {
    final names = _names;
    if (isBusy() || names.isEmpty || names.values.contains(null)) return;
    if (!_wanted.every((draft) => draft.isComplete)) return;
    setState(() => _trouble = null);
    final services = ref.read(thisPhoneProvider).services;
    await act(() async {
      for (final MapEntry(key: draft, value: id) in names.entries) {
        try {
          await draft.saveAs(
            id!,
            services,
            now: switch (_before) {
              final before? => serviceNow(services, before),
              null => null,
            },
          );
        } on Trouble catch (trouble) {
          if (!mounted) return;
          FcHaptics.failed();
          setState(() {
            _trouble = trouble;
            _sent = draft.secrets;
          });
          return;
        }
        if (!mounted) return;
        _added.add(id);
        // The rest can be tried again without it.
        draft.isWanted = _drafts.length == 1;
      }
      widget.onAdded?.call(_added);
      Navigator.pop(context);
    });
  }

  String? _problem(Words words) {
    if (_trouble case final trouble?) {
      return words.serviceTrouble(trouble, secrets: _sent);
    }
    return switch (_paste.problem) {
      McpPasteProblem.unreadable => words.servicesUnreadable,
      McpPasteProblem.noServer => words.servicesNoServer,
      McpPasteProblem.severalCommands => words.servicesOneCommand,
      null when _before != null && _paste.wishes.length > 1 =>
        words.servicesOnlyOne,
      null when _drafts.length > 1 => null,
      null when _drafts.single.isContainer => words.servicesContainer,
      null => switch (_drafts.single.address) {
        AddressWithPassword() => words.servicesPassword,
        NoAddress() || GoodAddress() => null,
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final names = _names;
    final hasProgram = _wanted.any((draft) => draft.isProgram);
    final canAdd =
        _isReadable &&
        names.isNotEmpty &&
        !names.values.contains(null) &&
        _wanted.every((draft) => draft.isComplete);
    // Of several, each says it for itself.
    final address = _drafts.length == 1 ? _drafts.single.address : null;
    final isOther = _before != null && !_drafts.single.isSame && canAdd;
    final notes = [
      if (isOther) words.servicesOther,
      if (address case GoodAddress(isExposed: true))
        words.servicesNotPrivate
      else if (address case GoodAddress(isPlain: true) when !isOther)
        words.servicesPlain,
    ];
    return ListView(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        FcSection(
          footer: notes.isEmpty ? words.servicesAddressHelp : notes.join('\n'),
          children: [
            FcFieldRow(
              label: words.servicesAddress,
              controller: _text,
              hint: 'https://mcp.example.com/mcp',
              error: _problem(words),
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              autocorrect: false,
              autofocus: _before == null,
              pasteButton: true,
              onChanged: _onText,
            ),
          ],
        ),
        if (_isReadable)
          for (final draft in _drafts)
            DraftFields(
              key: ObjectKey(draft),
              draft: draft,
              isOneOfMany: _drafts.length > 1,
              isTaken: names.containsKey(draft) && names[draft] == null,
              onChanged: _onChanged,
              onDone: () => unawaited(_add()),
            ),
        if (canAdd && hasProgram) const LinuxFirst(),
        BottomAction(
          child: FcButton(
            label: _before != null && !_drafts.single.asksToRun
                ? words.appSave
                : names.length > 1
                ? words.servicesAllConnect(names.length)
                : hasProgram
                ? words.servicesAllow
                : words.servicesConnect,
            size: FcButtonSize.large,
            expand: true,
            busy: isBusy(),
            onPressed: canAdd ? () => unawaited(_add()) : null,
          ),
        ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
