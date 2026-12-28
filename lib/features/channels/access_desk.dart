import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/draft.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../agents/parts/changes.dart' show lastingContext;
import 'channel_logic.dart';

/// What to change in the settings, made from who may write at that moment.
typedef AccessChange = Map<String, Object?> Function(Access now);

/// For the pages that show and change who may write in a messenger. A change is
/// seen at once, and saved after the one before it.
mixin AccessDesk<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  ChannelView get channel;

  int _saved = 0;

  /// The settings after the last change, until they are read again.
  Map<String, Object?>? _latest;

  /// Everything the user has changed since it was saved last.
  late final Draft<List<AccessChange>> _draft = Draft(_save);

  /// These two outlive the page: what was tapped last may be saved only after it
  /// was left, and what was removed can still be brought back.
  late final Channels channels;
  late final BuildContext _lasting;

  @override
  void initState() {
    super.initState();
    channels = ref.read(thisPhoneProvider).channels;
    _lasting = lastingContext(context);
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  static Map<String, Object?> _applied(
    Map<String, Object?> settings,
    List<AccessChange> changes,
  ) {
    var now = settings;
    for (final change in changes) {
      now = {...now, ...change(Access(now))};
    }
    return now;
  }

  /// Makes the changes from what is stored at that moment: meanwhile, somebody
  /// may have been let in elsewhere.
  Future<bool> _save(List<AccessChange> changes) => attempt(_lasting, () async {
    final id = channel.id;
    final before = await channels.settingsOf(id);
    final after = _applied(before, changes);
    await channels.save(id, settings: settingsPatch(before, after));
    final latest = await channels.settingsOf(id);
    if (!mounted) return;
    setState(() {
      _latest = latest;
      _saved++;
    });
  });

  Future<bool> change(AccessChange change) =>
      _draft.want([...?_draft.value, change]);

  Future<Map<String, Object?>> _read() async {
    final settings = await channels.settingsOf(channel.id);
    _latest = null;
    return settings;
  }

  /// A sliver made of the settings as they are after everything the user has
  /// changed.
  Widget accessSliver(
    Widget Function(BuildContext context, Map<String, Object?> settings)
    builder,
  ) => Loaded<Map<String, Object?>>.sliver(
    about: (channel, _saved),
    load: _read,
    builder: (context, stored, _) => ValueListenableBuilder(
      valueListenable: _draft,
      builder: (context, changes, _) =>
          builder(context, _applied(_latest ?? stored, changes ?? const [])),
    ),
  );
}
