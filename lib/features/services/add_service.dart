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
import 'service_draft.dart';
import 'service_words.dart';

/// Asks for a service, connects it and opens its page.
Future<void> addService(BuildContext context) async {
  var added = const <String>[];
  await showFcSheet<void>(
    context,
    title: context.words.servicesAdd,
    initial: 0.9,
    builder: (context) => _AddService(onAdded: (names) => added = names),
  );
  // Of several, the list shows how they are doing.
  if (added case [final name] when context.mounted) {
    context.open(ServiceSpot(name));
  }
}

class _AddService extends ConsumerStatefulWidget {
  const _AddService({required this.onAdded});

  final ValueChanged<List<String>> onAdded;

  @override
  ConsumerState<_AddService> createState() => _AddServiceState();
}

class _AddServiceState extends ConsumerState<_AddService> with Acting {
  final _text = TextEditingController();
  final List<ServiceDraft> _drafts = [ServiceDraft()];
  McpPaste _paste = McpPaste.read('');
  Trouble? _trouble;

  /// What was sent when [_trouble] came.
  List<String> _sent = const [];

  /// Those that were added before one of them did not work.
  final List<String> _added = [];

  @override
  void initState() {
    super.initState();
    _read('');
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
    _paste = McpPaste.read(text);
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

  void _onText(String text) => setState(() {
    _trouble = null;
    _read(text);
  });

  void _onChanged() => setState(() => _trouble = null);

  Set<String> get _taken => {
    for (final service in ref.read(thisPhoneProvider).services.all.value)
      service.name,
  };

  List<ServiceDraft> get _wanted => _drafts.length == 1
      ? _drafts
      : [
          for (final draft in _drafts)
            if (draft.isWanted && draft.isComplete) draft,
        ];

  /// The name for each of the wanted, or null for one that is taken.
  Map<ServiceDraft, String?> get _names {
    final taken = _taken;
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
          await draft.saveAs(id!, services);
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
      widget.onAdded(_added);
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
      null when _drafts.length > 1 => null,
      null when _drafts.single.isContainer => words.servicesContainer,
      null => switch (_drafts.single.address) {
        AddressNotPrivate() => words.servicesNotPrivate,
        AddressWithPassword() => words.servicesPassword,
        NoAddress() || GoodAddress() => null,
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final names = _names;
    final hasProgram = _wanted.any((draft) => draft.program != null);
    final canAdd =
        _paste.problem == null &&
        names.isNotEmpty &&
        !names.values.contains(null) &&
        _wanted.every((draft) => draft.isComplete);
    final isPlain =
        _drafts.length == 1 &&
        switch (_drafts.single.address) {
          GoodAddress(:final isPlain) => isPlain,
          _ => false,
        };
    return ListView(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        FcSection(
          footer: isPlain ? words.servicesPlain : words.servicesAddressHelp,
          children: [
            FcFieldRow(
              label: words.servicesAddress,
              controller: _text,
              hint: 'https://mcp.example.com/mcp',
              error: _problem(words),
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              autocorrect: false,
              autofocus: true,
              pasteButton: true,
              onChanged: _onText,
            ),
          ],
        ),
        if (_paste.problem == null)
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
            label: names.length > 1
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
