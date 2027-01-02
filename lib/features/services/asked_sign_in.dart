import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'connect_waiting.dart';
import 'service_words.dart';

/// Opens the page of a service when an agent wants to connect it and the user has
/// agreed in the chat. Stands around the app, because that can be any chat.
class AskedSignIn extends ConsumerStatefulWidget {
  const AskedSignIn({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AskedSignIn> createState() => _AskedSignInState();
}

class _AskedSignInState extends ConsumerState<AskedSignIn> {
  late final Services _services = ref.read(thisPhoneProvider).services;
  late final StreamSubscription<ServiceSignIn?> _asked;

  @override
  void initState() {
    super.initState();
    _asked = _services.asked.changes.listen((signIn) {
      if (signIn != null && mounted) unawaited(_show(signIn));
    });
  }

  @override
  void dispose() {
    unawaited(_asked.cancel());
    super.dispose();
  }

  Future<void> _show(ServiceSignIn signIn) async {
    // With a code, the user opens it once they have seen that.
    if (signIn.code == null) {
      unawaited(attempt(context, () => _services.openPage(signIn)));
    }
    await showFcSheet<void>(
      context,
      title: '',
      initial: 0.6,
      builder: (context) => _Waiting(signIn, _services.asked),
    );
    if (_services.asked.value?.id != signIn.id) return;
    try {
      await _services.cancelSignIn(signIn.id);
    } on Trouble {
      // The agent is gone, and its sign-in with it.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Closes by itself when the sign-in is over. The agent goes on then, and says
/// what has become of it.
class _Waiting extends StatefulWidget {
  const _Waiting(this.signIn, this.asked);

  final ServiceSignIn signIn;
  final Live<ServiceSignIn?> asked;

  @override
  State<_Waiting> createState() => _WaitingState();
}

class _WaitingState extends State<_Waiting> {
  bool _isClosed = false;

  void _close() {
    if (_isClosed || !mounted) return;
    _isClosed = true;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context)!;
    route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.asked.watch(context)?.id != widget.signIn.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _close());
    }
    final margin = FcWidth.of(context).margin;
    return SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(margin, 0, margin, FcSpace.x6),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FcSpace.form),
              child: ConnectWaiting(
                signIn: widget.signIn,
                name: context.words.serviceName(widget.signIn.server),
                onCancel: _close,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
