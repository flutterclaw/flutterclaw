import 'dart:async';

import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import 'attempt.dart';

/// Shows something that has to be fetched first: gray shapes while it is on its
/// way, and a button to try again when it does not arrive.
class Loaded<T> extends StatefulWidget {
  const Loaded({
    required this.load,
    required this.builder,
    this.about,
    this.say,
    this.waiting = const FcSkeleton.rows(4),
    super.key,
  }) : isSliver = false;

  /// For the `slivers` of a page. [builder] returns a sliver.
  const Loaded.sliver({
    required this.load,
    required this.builder,
    this.about,
    this.say,
    this.waiting = const FcSkeleton.rows(6),
    super.key,
  }) : isSliver = true;

  final Future<T> Function() load;

  /// Gets a function that fetches it again. What is there stays until then.
  final Widget Function(BuildContext context, T value, Future<void> Function())
  builder;

  /// Fetches again when this is another one: an id, a revision.
  final Object? about;

  /// Words a trouble where the general words do not fit.
  final String Function(Trouble trouble)? say;

  final Widget waiting;
  final bool isSliver;

  @override
  State<Loaded<T>> createState() => _LoadedState<T>();
}

class _LoadedState<T> extends State<Loaded<T>> {
  /// What is quick does not flash gray shapes.
  static const Duration _patience = Duration(milliseconds: 200);

  T? _value;
  bool _hasValue = false;
  bool _isLate = false;
  Trouble? _trouble;
  int _run = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(Loaded<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.about != widget.about) unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final run = ++_run;
    _trouble = null;
    _isLate = false;
    _timer?.cancel();
    if (!_hasValue) {
      _timer = Timer(_patience, () => setState(() => _isLate = true));
    }
    try {
      final value = await widget.load();
      if (!mounted || run != _run) return;
      setState(() {
        _value = value;
        _hasValue = true;
      });
    } on Exception catch (error, trace) {
      if (!mounted || run != _run) return;
      setState(() => _trouble = troubleOf(error, trace));
    } finally {
      if (run == _run) _timer?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hasValue) return widget.builder(context, _value as T, _load);
    final content = switch (_trouble) {
      final trouble? => TroubleView(
        trouble,
        say: widget.say,
        onRetry: () => setState(() => unawaited(_load())),
      ),
      null when _isLate => widget.waiting,
      null => const SizedBox.shrink(),
    };
    if (!widget.isSliver) return content;
    return _trouble == null
        ? SliverToBoxAdapter(child: content)
        : SliverFillRemaining(hasScrollBody: false, child: content);
  }
}

/// In place of something that could not be loaded.
class TroubleView extends StatelessWidget {
  const TroubleView(this.trouble, {this.onRetry, this.say, super.key});

  final Trouble trouble;

  /// Null where trying again is no use.
  final VoidCallback? onRetry;

  /// Words the trouble where the general words do not fit.
  final String Function(Trouble trouble)? say;

  @override
  Widget build(BuildContext context) => Center(
    child: FcEmpty(
      icon: switch (trouble.kind) {
        TroubleKind.offline ||
        TroubleKind.unreachable ||
        TroubleKind.timeout => FcIcon.offline,
        _ => FcIcon.warning,
      },
      title: (say ?? context.words.trouble)(trouble),
      text: trouble.detail,
      action: onRetry == null ? null : context.words.appTryAgain,
      onAction: onRetry,
    ),
  );
}
