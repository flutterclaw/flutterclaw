import 'package:fc_client/fc_client.dart' show Routine;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart'
    show PhoneAbility, PhoneFailed, PhoneUnavailable;
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart' show PlaceAccess;
import '../../../words/words.dart';
import '../delivery.dart';
import '../schedule/trigger_draft.dart';
import '../schedule_words.dart';
import '../trigger_words.dart';

/// What a routine waits for: the kind of thing, then only what that needs, and
/// what it costs.
class TriggerFields extends ConsumerStatefulWidget {
  const TriggerFields({
    required this.draft,
    required this.onChanged,
    required this.showsProblem,
    required this.others,
    this.beginsWithPage = false,
    super.key,
  });

  final TriggerDraft draft;

  /// The routines this one can run after.
  final List<Routine> others;
  final ValueChanged<TriggerDraft> onChanged;

  /// The user has tried to save.
  final bool showsProblem;

  /// Whether to begin in the field for the address of a page.
  final bool beginsWithPage;

  @override
  ConsumerState<TriggerFields> createState() => _TriggerFieldsState();
}

class _TriggerFieldsState extends ConsumerState<TriggerFields> {
  static const _paces = [
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(hours: 1),
    Duration(hours: 2),
    Duration(hours: 6),
    Duration(hours: 12),
    Duration(days: 1),
  ];
  static const List<double> _radii = [50, 100, 200, 500, 1000, 5000];

  late final _address = TextEditingController(text: _draft.address);
  late final _path = TextEditingController(text: _draft.path);
  late final _text = TextEditingController(text: _draft.text);
  late final _sender = TextEditingController(text: _draft.sender);
  late final _name = TextEditingController(text: _draft.placeName);
  late final _position = TextEditingController(text: _draft.position);
  bool _isLocating = false;

  TriggerDraft get _draft => widget.draft;

  @override
  void dispose() {
    for (final field in [_address, _path, _text, _sender, _name, _position]) {
      field.dispose();
    }
    super.dispose();
  }

  void _change(TriggerDraft draft) {
    if (mounted) widget.onChanged(draft);
  }

  /// Fills in where the phone is now, after the phone has asked the user.
  Future<void> _locate() async {
    final words = context.words;
    final phone = ref.read(phoneProvider);
    setState(() => _isLocating = true);
    try {
      await phone.request(PhoneAbility.location);
      final here = await phone.locator.current();
      if (!mounted) return;
      _position.text = TriggerDraft.positionText(here.latitude, here.longitude);
      _change(_draft.copyWith(position: _position.text));
    } on PhoneUnavailable {
      if (mounted) showFcNotice(context, words.routinesWhereNotAllowed);
    } on PhoneFailed {
      if (mounted) showFcNotice(context, words.routinesWhereUnknown);
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final canWatchPlaces =
        ref.watch(thisPhoneProvider).triggers.places.access.watch(context) !=
        PlaceAccess.unsupported;
    final kind = _draft.kind;
    return FcSection(
      footer: _cost(words),
      children: [
        _menu(
          title: words.routinesWaitsFor,
          values: [
            for (final kind in TriggerKind.values)
              if (canWatchPlaces || !kind.isPlace || kind == _draft.kind) kind,
          ],
          chosen: kind,
          label: _kind,
          onChosen: (kind) => _change(_draft.copyWith(kind: kind)),
        ),
        ...switch (kind) {
          TriggerKind.page => [
            FcFieldRow(
              label: words.routinesPage,
              controller: _address,
              hint: 'example.com/news',
              keyboardType: TextInputType.url,
              autocorrect: false,
              pasteButton: true,
              autofocus: widget.beginsWithPage,
              error: _draft.url == null
                  ? _errorOf(_draft.address, words.routinesPageMissing)
                  : null,
              onChanged: (value) => _change(_draft.copyWith(address: value)),
            ),
            if (_draft.isHome)
              FcSwitchRow(
                title: words.routinesHomeSwitch,
                subtitle: widget.showsProblem && !_draft.agreesToHome
                    ? words.routinesHomeMissing
                    : words.routinesHomeWhy,
                value: _draft.agreesToHome,
                onChanged: (value) =>
                    _change(_draft.copyWith(agreesToHome: value)),
              ),
            _onlyWith(words),
            _pace(words),
          ],
          TriggerKind.file => [
            FcFieldRow(
              label: words.routinesFile,
              controller: _path,
              hint: 'notes/shopping.md',
              autocorrect: false,
              error: _errorOf('', words.routinesFileMissing),
              onChanged: (value) => _change(_draft.copyWith(path: value)),
            ),
            _onlyWith(words),
            _pace(words),
          ],
          TriggerKind.mail => _mail(words),
          TriggerKind.message => _message(words),
          TriggerKind.arrive ||
          TriggerKind.leave ||
          TriggerKind.both => _place(words),
          TriggerKind.after => _after(words),
          TriggerKind.charger || TriggerKind.webhook => const [],
        },
      ],
    );
  }

  String _kind(TriggerKind kind) {
    final words = context.words;
    return switch (kind) {
      TriggerKind.page => words.routinesKindPage,
      TriggerKind.file => words.routinesKindFile,
      TriggerKind.mail => words.routinesKindMail,
      TriggerKind.message => words.routinesKindMessage,
      TriggerKind.arrive => words.routinesKindArrive,
      TriggerKind.leave => words.routinesKindLeave,
      TriggerKind.both => words.routinesKindBoth,
      TriggerKind.after => words.routinesKindAfter,
      TriggerKind.charger => words.routinesOnCharger,
      TriggerKind.webhook => words.routinesKindWebhook,
    };
  }

  String _cost(Words words) => switch (_draft.kind) {
    TriggerKind.page ||
    TriggerKind.file ||
    TriggerKind.mail => words.routinesCostLooks,
    TriggerKind.message => words.routinesCostMessage,
    TriggerKind.arrive || TriggerKind.leave || TriggerKind.both =>
      _draft.radius < 100
          ? '${words.routinesCostPlace} ${words.routinesCostSmallPlace}'
          : words.routinesCostPlace,
    TriggerKind.after =>
      widget.showsProblem && !_draft.isComplete
          ? words.routinesAfterMissing
          : words.routinesCostAfter,
    TriggerKind.charger => words.routinesCostCharger,
    TriggerKind.webhook => words.routinesCostWebhook,
  };

  /// Said while something wrong stands there, and for an empty field only when
  /// the user wanted to save.
  String? _errorOf(String typed, String said) =>
      !_draft.isComplete && (widget.showsProblem || typed.trim().length > 12)
      ? said
      : null;

  Widget _onlyWith(Words words) => FcFieldRow(
    label: words.routinesOnlyWith,
    controller: _text,
    hint: words.routinesOnlyWithHint,
    onChanged: (value) => _change(_draft.copyWith(text: value)),
  );

  Widget _pace(Words words) => _menu(
    title: words.routinesLooks,
    values: [..._paces, if (!_paces.contains(_draft.every)) _draft.every],
    chosen: _draft.every,
    label: words.everyInterval,
    onChosen: (every) => _change(_draft.copyWith(every: every)),
  );

  List<Widget> _mail(Words words) {
    final accounts = ref.watch(thisPhoneProvider).mail.all.watch(context);
    if (accounts.isEmpty) {
      return [
        FcRow(
          icon: FcIcon.mail,
          title: words.emailAdd,
          subtitle: words.routinesMailMissing,
          // The editor is a cover and has no pages of its own.
          onTap: () => context.cover(const SettingsCover([EmailSpot()])),
        ),
      ];
    }
    final chosen = _draft.mailAccount;
    return [
      if (accounts.length > 1 || chosen != null)
        _menu<String?>(
          title: words.emailAccount,
          values: {
            null,
            for (final account in accounts.skip(1)) account.address,
            ?chosen,
          }.toList(),
          chosen: chosen,
          label: (address) => address ?? accounts.first.address,
          onChosen: (address) =>
              _change(_draft.copyWith(mailAccount: () => address)),
        ),
      FcFieldRow(
        label: words.routinesMailFrom,
        controller: _sender,
        hint: words.routinesMailFromHint,
        autocorrect: false,
        onChanged: (value) => _change(_draft.copyWith(sender: value)),
      ),
      FcFieldRow(
        label: words.routinesMailSubject,
        controller: _text,
        hint: words.routinesOnlyWithHint,
        onChanged: (value) => _change(_draft.copyWith(text: value)),
      ),
      _pace(words),
    ];
  }

  List<Widget> _message(Words words) {
    final channels = ref.watch(thisPhoneProvider).channels.all.watch(context);
    final chat = _draft.chat;
    return [
      _menu<String?>(
        title: words.routinesMessenger,
        values: {
          null,
          for (final channel in channels)
            if (channel.isConfigured) channel.id,
          ?_draft.channel,
        }.toList(),
        chosen: _draft.channel,
        label: (id) =>
            id == null ? words.routinesAnyMessenger : words.messenger(id),
        // A chat belongs to its messenger.
        onChosen: (id) => _change(
          _draft.copyWith(
            channel: () => id,
            chat: id == _draft.channel ? null : () => null,
          ),
        ),
      ),
      if (chat != null)
        FcRow(
          title: words.routinesOnlyChat,
          value: chat,
          trailing: FcIconButton(
            icon: FcIcon.close,
            label: words.routinesAnyChat,
            size: FcButtonSize.small,
            quiet: true,
            onPressed: () => _change(_draft.copyWith(chat: () => null)),
          ),
        ),
      _onlyWith(words),
    ];
  }

  List<Widget> _after(Words words) {
    final others = widget.others;
    final chosen = others
        .where((routine) => routine.id == _draft.routineId)
        .firstOrNull;
    return [
      if (others.isEmpty)
        FcRow(title: words.routinesAfterNone)
      else
        _menu<Routine?>(
          title: words.routinesAfterWhich,
          values: others,
          chosen: chosen,
          label: (routine) => routine?.name ?? words.routinesAfterChoose,
          onChosen: (routine) => _change(
            _draft.copyWith(
              before: () =>
                  routine == null ? null : (id: routine.id, name: routine.name),
            ),
          ),
        ),
    ];
  }

  List<Widget> _place(Words words) => [
    FcFieldRow(
      label: words.routinesPlaceName,
      controller: _name,
      hint: words.routinesPlaceNameHint,
      onChanged: (value) => _change(_draft.copyWith(placeName: value)),
    ),
    FcFieldRow(
      label: words.routinesWhere,
      controller: _position,
      hint: '52.52000, 13.40500',
      keyboardType: TextInputType.text,
      autocorrect: false,
      error: _errorOf(_draft.position, words.routinesWhereMissing),
      onChanged: (value) => _change(_draft.copyWith(position: value)),
    ),
    FcButtonRow(
      label: words.routinesWhereNow,
      icon: FcIcon.location,
      busy: _isLocating,
      onPressed: _isLocating ? null : _locate,
    ),
    _menu(
      title: words.routinesWithin,
      values: [..._radii, if (!_radii.contains(_draft.radius)) _draft.radius],
      chosen: _draft.radius,
      label: words.distance,
      onChosen: (radius) => _change(_draft.copyWith(radius: radius)),
    ),
  ];

  Widget _menu<T>({
    required String title,
    required List<T> values,
    required T chosen,
    required String Function(T value) label,
    required ValueChanged<T> onChosen,
  }) => FcMenu(
    actions: [
      for (final value in values)
        FcAction(
          label: label(value),
          selected: value == chosen,
          onSelected: () => onChosen(value),
        ),
    ],
    builder: (context, open) => FcRow(
      title: title,
      value: label(chosen),
      trailing: const FcRowArrow.choice(),
      disclosure: false,
      onTap: open,
    ),
  );
}
