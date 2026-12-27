import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../navigation/app_navigator.dart';
import '../services/app_services.dart';

/// Tells once that the chats of this phone could not be read, over whatever is on
/// the screen: without it, somebody would find their chats gone and not know
/// why. Later the page about storage still says it.
class DamagedNews extends ConsumerStatefulWidget {
  const DamagedNews({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<DamagedNews> createState() => _DamagedNewsState();
}

class _DamagedNewsState extends ConsumerState<DamagedNews> {
  StreamSubscription<DataState>? _news;

  @override
  void initState() {
    super.initState();
    final data = ref.read(thisPhoneProvider).storage.data;
    _news = data.changes.listen((state) => unawaited(_tell(state)));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_tell(data.value)),
    );
  }

  @override
  void dispose() {
    unawaited(_news?.cancel());
    super.dispose();
  }

  Future<void> _tell(DataState state) async {
    final path = state.damagedCopy?.path;
    if (path == null || !mounted) return;
    final told = ref.read(preferencesProvider).text('damaged_told');
    if (told.value == path) return;
    told.value = path;
    final words = context.words;
    final navigator = AppNavigator.of(context);
    final wantsMore = await showFcConfirm(
      context,
      title: words.linkDamagedTitle,
      message: words.linkDamagedText,
      confirm: words.linkDamagedShow,
      cancel: words.appClose,
    );
    if (wantsMore) navigator.cover(const SettingsCover([StorageSpot()]));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
