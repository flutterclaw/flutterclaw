import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show AgentSummary, ChatMessage, phoneMachineId;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'connect_key.dart';
import 'connect_waiting.dart';
import 'connector_words.dart';
import 'service_names.dart';
import 'service_words.dart';

/// Connects [connector]: one button, the page of the service, done.
Future<void> connectService(
  BuildContext context,
  WidgetRef ref,
  Connector connector,
) {
  final all = ref.read(thisPhoneProvider).services.all.value;
  final known = all.where(connector.isBehind).firstOrNull;
  final server = connector.server;
  return _show(
    context,
    known ??
        McpServer(
          name: freeId(server.name, {for (final other in all) other.name}),
          url: connector.url,
          title: server.title,
        ),
  );
}

/// Signs in at [service], which is there and does not work without an account.
Future<void> signInAt(BuildContext context, McpServer service) =>
    _show(context, service, startsNow: true);

/// Connects [service], a new one next to another account at the same address.
Future<void> connectAnother(BuildContext context, McpServer service) =>
    _show(context, service, isAnother: true);

Future<void> _show(
  BuildContext context,
  McpServer service, {
  bool startsNow = false,
  bool isAnother = false,
}) => showFcSheet<void>(
  context,
  title: '',
  initial: 0.7,
  builder: (_) =>
      _Connect(service: service, startsNow: startsNow, isAnother: isAnother),
);

class _Connect extends ConsumerStatefulWidget {
  const _Connect({
    required this.service,
    required this.startsNow,
    required this.isAnother,
  });

  final McpServer service;

  /// The user has asked for the browser already.
  final bool startsNow;

  /// The browser may still know the first account, and would connect it twice.
  final bool isAnother;

  @override
  ConsumerState<_Connect> createState() => _ConnectState();
}

class _ConnectState extends ConsumerState<_Connect> with Acting {
  late final Connector? _connector = Connector.of(widget.service);
  late final Services _services = ref.read(thisPhoneProvider).services;
  late bool _takesKey = _connector?.login == ConnectorLogin.key;

  /// The sign-in, from the tap on the button to its end. To stop listening gives
  /// it up.
  StreamSubscription<ServiceStep>? _run;
  ServiceSignIn? _signIn;
  McpServer? _saved;

  /// Why the last attempt did not work, in words.
  String? _problem;

  String get _name => context.words.serviceName(widget.service);

  @override
  void initState() {
    super.initState();
    if (widget.startsNow) _start();
  }

  @override
  void dispose() {
    unawaited(_run?.cancel());
    super.dispose();
  }

  void _start() {
    _problem = null;
    _run = _services
        .signIn(widget.service)
        .listen(
          (step) => setState(() {
            switch (step) {
              case ServiceInBrowser(:final signIn):
                _signIn = signIn;
              case ServiceSignedIn(:final service):
                _signedIn(service);
            }
          }),
          onError: (Object error) => _ended(troubleOf(error)),
          onDone: () => _run = null,
        );
  }

  /// The sign-in is done, but the service may still not work with it.
  void _signedIn(McpServer service) {
    final words = context.words;
    switch (service.state) {
      case McpConnectionState.ready || McpConnectionState.connecting:
        _arrived(service);
      case McpConnectionState.needsLogin:
        _signIn = null;
        _run = null;
        _problem = words.connectorNoAccess(_name);
      default:
        _signIn = null;
        _run = null;
        _problem = words.connectorSilent(_name);
    }
  }

  void _arrived(McpServer service) {
    _signIn = null;
    _saved = service;
    FcHaptics.finished();
  }

  void _ended(Trouble trouble) {
    FcHaptics.failed();
    setState(() {
      _signIn = null;
      _run = null;
      _takesKey |= trouble.reason == SignInProblem.notOffered.name;
      _problem = context.words.connectTrouble(trouble, _name);
    });
  }

  void _cancel() {
    unawaited(_run?.cancel());
    setState(() {
      _run = null;
      _signIn = null;
    });
  }

  /// Saves the service, with [key] if it takes one.
  Future<void> _save([String? key]) => act(() async {
    setState(() => _problem = null);
    try {
      final saved = await _services.save(widget.service, credential: key);
      if (!mounted) return;
      setState(() {
        switch (saved.state) {
          case McpConnectionState.ready || McpConnectionState.connecting:
            _arrived(saved);
          case McpConnectionState.needsLogin when key == null:
            // It has changed its mind about accounts.
            _start();
          case McpConnectionState.needsLogin:
            _problem = '${context.words.servicesRefused}.';
          default:
            _problem = context.words.servicesCantReach;
        }
      });
    } on Trouble catch (trouble) {
      if (!mounted) return;
      final words = context.words;
      setState(
        () => _problem = words.connectTrouble(trouble, _name, secrets: [?key]),
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: FcSpace.x6),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FcSpace.form),
              child: switch (_signIn) {
                final signIn? => Inset(
                  child: ConnectWaiting(
                    signIn: signIn,
                    name: _name,
                    onCancel: _cancel,
                  ),
                ),
                null => switch (_saved) {
                  final saved? => _Done(saved),
                  null => _offer(context),
                },
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _offer(BuildContext context) {
    final words = context.words;
    final isOpen = _connector?.login == ConnectorLogin.none;
    final problem = _problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StepHeader(
          name: _name,
          title: words.connectorTitle(_name),
          text: switch (_connector) {
            final connector? => words.connectorAbout(connector),
            null => null,
          },
        ),
        const SizedBox(height: FcSpace.x6),
        if (problem != null) ...[
          Inset(
            child: Semantics(
              liveRegion: true,
              child: FcBanner(tone: FcTone.danger, text: problem),
            ),
          ),
          const SizedBox(height: FcSpace.x4),
        ],
        if (widget.isAnother) ...[
          Inset(
            child: FcBanner(
              tone: FcTone.neutral,
              text: words.connectorAnotherBrowser,
            ),
          ),
          const SizedBox(height: FcSpace.x4),
        ],
        if (_takesKey)
          ConnectKey(
            name: _name,
            page: _connector?.keyPage,
            isBusy: isBusy(),
            onKey: (key) => unawaited(_save(key)),
          )
        else ...[
          Inset(
            child: WholeWords(
              isOpen
                  ? words.connectorOpenText
                  : words.connectorSignInText(_name),
              textAlign: TextAlign.center,
              style: context.type.callout.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: FcSpace.x4),
          Inset(
            child: FcButton(
              label: isOpen ? words.servicesConnect : words.connectorSignIn,
              size: FcButtonSize.large,
              expand: true,
              busy: isBusy() || _run != null,
              onPressed: isOpen
                  ? () => unawaited(_save())
                  : () => setState(_start),
            ),
          ),
          // Some companies let nobody sign in to apps, but give out keys.
          if (_connector?.keyPage != null && _run == null) ...[
            const SizedBox(height: FcSpace.x1),
            Inset(
              child: FcButton(
                label: words.accountsKeyInstead,
                kind: FcButtonKind.plain,
                onPressed: () => setState(() {
                  _problem = null;
                  _takesKey = true;
                }),
              ),
            ),
          ],
        ],
        const SizedBox(height: FcSpace.x3),
        Inset(
          child: WholeWords(
            words.connectorLeaves,
            textAlign: TextAlign.center,
            style: context.type.footnote.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

/// It works, and what can be done with it.
class _Done extends ConsumerWidget {
  const _Done(this.service);

  final McpServer service;

  /// The usual agent if it has the service, or the first one that does. Agents
  /// of other machines never do.
  AgentSummary? _agent(WidgetRef ref) {
    bool has(AgentSummary agent) =>
        agent.machineId == phoneMachineId &&
        (service.agentIds?.contains(agent.id) ?? true);
    final usual = usualAgent(ref);
    if (usual != null && has(usual)) return usual;
    final phone = ref.read(fleetProvider).find(phoneMachineId);
    return phone?.agents.all.value.where(has).firstOrNull;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final name = words.serviceName(service);
    final agent = _agent(ref);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: StepHeader(
            name: name,
            art: const FcEmblem(FcIcon.check),
            title: words.connectorDone(name),
            text: words.connectorDoneText,
          ),
        ),
        const SizedBox(height: FcSpace.x6),
        if (agent != null)
          Inset(
            child: FcButton(
              label: words.connectorTry,
              size: FcButtonSize.large,
              expand: true,
              // Closes the sheet as well.
              onPressed: () => startChat(
                context,
                ref,
                agent: agent,
                message: ChatMessage(text: words.connectorTryText(name)),
              ),
            ),
          ),
        const SizedBox(height: FcSpace.x1),
        Inset(
          child: FcButton(
            label: words.appDone,
            kind: FcButtonKind.plain,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}
