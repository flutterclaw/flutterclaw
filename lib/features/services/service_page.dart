import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/draft.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/name_in_bar.dart';
import '../../app/parts/page_head.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'connect_sheet.dart';
import 'program_needs.dart';
import 'program_settings.dart';
import 'service_actions.dart';
import 'service_form.dart';
import 'service_names.dart';
import 'service_problem.dart';
import 'service_words.dart';

/// One service: how it is doing, who may use it and what it offers.
class ServicePage extends ConsumerWidget {
  const ServicePage({required this.serviceName, super.key});

  final String serviceName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref
        .watch(thisPhoneProvider)
        .services
        .all
        .watch(context)
        .where((service) => service.name == serviceName)
        .firstOrNull;
    final words = context.words;
    return PhoneGate(
      title: service == null
          ? serviceTitle(serviceName)
          : words.serviceName(service),
      child: service == null
          ? FcPage(
              title: serviceTitle(serviceName),
              grouped: true,
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: FcEmpty(
                      icon: FcIcon.tool,
                      title: words.servicesGone,
                    ),
                  ),
                ),
              ],
            )
          : _Service(
              key: ValueKey(service.name),
              service: service,
              // From here, because this context outlives the removed service.
              onRemoved: () {
                if (context.mounted) context.leave();
              },
            ),
    );
  }
}

class _Service extends ConsumerStatefulWidget {
  const _Service({required this.service, required this.onRemoved, super.key});

  final McpServer service;
  final VoidCallback onRemoved;

  @override
  ConsumerState<_Service> createState() => _ServiceState();
}

class _ServiceState extends ConsumerState<_Service> with Acting, NameInBar {
  // These outlive the page: the last tap may be saved only after it was left.
  late final Services _services;
  late final BuildContext _lasting;

  /// Who may use it, and whether anybody.
  late final Draft<McpServer> _draft = Draft(_save);

  Future<bool> _save(McpServer wish) => attempt(
    _lasting,
    () => _services.save(
      serviceNow(
        _services,
        wish,
      ).copyWith(isEnabled: wish.isEnabled, agentIds: () => wish.agentIds),
    ),
    // Only asked for while there is somewhere to say it.
    say: (trouble) => _lasting.words.serviceTrouble(trouble),
  );

  @override
  void initState() {
    super.initState();
    _services = ref.read(thisPhoneProvider).services;
    _lasting = lastingContext(context);
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _enterKey() async {
    final words = context.words;
    final key = await showFcPrompt(
      context,
      title: words.servicesKey,
      message: words.servicesKeyHelp,
      confirm: words.appSave,
      secret: true,
    );
    final trimmed = key?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    await act(
      () => _services.save(
        serviceNow(_services, widget.service),
        credential: trimmed,
      ),
      key: 'key',
      done: words.servicesKeyStored,
      say: (trouble) => words.serviceTrouble(trouble, secrets: [trimmed]),
    );
  }

  Future<void> _edit(McpServer service) =>
      editService(context, serviceNow(_services, service));

  Future<void> _removeKey() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.servicesKeyRemoveTitle,
      message: words.servicesKeyRemoveText,
      confirm: words.appRemove,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await act(
      () => _services.removeCredential(widget.service.name),
      key: 'key',
      say: words.serviceTrouble,
    );
  }

  Future<void> _signOut() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.connectorSignOutTitle(words.serviceName(widget.service)),
      message: words.connectorSignOutText,
      confirm: words.connectorSignOut,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await act(
      () => _services.removeCredential(widget.service.name),
      key: 'key',
      say: words.serviceTrouble,
    );
  }

  Future<void> _remove() async {
    final gone = await removeService(context, _services, widget.service);
    if (gone) widget.onRemoved();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _draft,
    builder: (context, draft, _) => _page(
      context,
      draft == null
          ? widget.service
          : widget.service.copyWith(
              isEnabled: draft.isEnabled,
              agentIds: () => draft.agentIds,
            ),
    ),
  );

  Widget _page(BuildContext context, McpServer service) {
    final words = context.words;
    final title = words.serviceName(service);
    final agents = ref.watch(thisPhoneProvider).agents.all.watch(context);
    final allowed = service.agentIds;
    final program = service.program;
    final isReady =
        service.isEnabled && service.state == McpConnectionState.ready;
    final cannotUseSignIn =
        service.isEnabled &&
        service.signIn == McpSignIn.active &&
        service.state == McpConnectionState.failed;
    return FcPage(
      title: inBar(title),
      grouped: true,
      controller: scroll,
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            key: headKey,
            nameKey: nameKey,
            art: Mark.letter(name: title, size: PageHead.artSize),
            title: title,
            subtitle: program?.line ?? '${service.url}',
            state: words.serviceState(service),
            tone: serviceTone(service),
          ),
        ),
        if (service.isEnabled &&
            (service.state == McpConnectionState.needsLogin ||
                service.state == McpConnectionState.failed))
          SliverToBoxAdapter(
            child: ServiceProblem(
              service: service,
              isBusy: isBusy('key') || isBusy('again'),
              onSignIn: () =>
                  unawaited(signInAt(context, serviceNow(_services, service))),
              onKey: () => unawaited(_enterKey()),
              onAddress: () => unawaited(_edit(service)),
              onAgain: () => unawaited(
                act(
                  () => _services.reconnect(service.name),
                  key: 'again',
                  say: words.serviceTrouble,
                ),
              ),
            ),
          ),
        if (program != null)
          SliverToBoxAdapter(child: ProgramNeeds(service: service)),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcSwitchRow(
                title: words.servicesUse,
                value: service.isEnabled,
                onChanged: (value) =>
                    unawaited(_draft.want(service.copyWith(isEnabled: value))),
              ),
              if (service.signIn == McpSignIn.active)
                FcRow(
                  title: words.connectorSignedIn,
                  busy: isBusy('key'),
                  trailing: FcButton(
                    label: words.connectorSignOut,
                    kind: FcButtonKind.plain,
                    size: FcButtonSize.small,
                    onPressed: () => unawaited(_signOut()),
                  ),
                ),
              // A service may have ended it without saying so clearly.
              if (service.wantsMore || cannotUseSignIn)
                FcButtonRow(
                  label: cannotUseSignIn
                      ? words.connectorSignInAgain
                      : words.connectorMoreAccess,
                  icon: FcIcon.key,
                  onPressed: () => unawaited(
                    signInAt(context, serviceNow(_services, service)),
                  ),
                ),
              if (service.signIn != McpSignIn.active && program == null)
                FcRow(
                  title: words.servicesKey,
                  value: service.hasCredential
                      ? words.servicesKeySaved
                      : words.servicesKeyNone,
                  busy: isBusy('key'),
                  trailing: service.hasCredential
                      ? FcIconButton(
                          icon: FcIcon.delete,
                          label: words.servicesKeyRemove,
                          onPressed: () => unawaited(_removeKey()),
                        )
                      : null,
                  onTap: () => unawaited(_enterKey()),
                ),
              FcButtonRow(
                label: words.servicesEdit,
                icon: FcIcon.edit,
                onPressed: () => unawaited(_edit(service)),
              ),
            ],
          ),
        ),
        // Before that, its settings belong to what is asked.
        if (program != null && service.state != McpConnectionState.needsConsent)
          SliverToBoxAdapter(child: ProgramSettings(service: service)),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.servicesWho,
            footer: allowed == null
                ? words.servicesWhoAll
                : allowed.isEmpty
                ? words.servicesWhoNone
                : words.servicesWhoSome,
            children: [
              for (final agent in agents)
                FcCheckRow.multiple(
                  title: agent.name,
                  leading: AgentOrb(
                    hue: hueOf(
                      context,
                      ref,
                      machineId: phoneMachineId(ref),
                      agentId: agent.id,
                    ),
                    size: FcSpace.x8,
                    emoji: agent.emoji.isEmpty ? null : agent.emoji,
                  ),
                  selected: allowed?.contains(agent.id) ?? true,
                  onTap: () =>
                      _toggle(service, agent.id, agents.map((a) => a.id)),
                ),
            ],
          ),
        ),
        if (isReady)
          Loaded<List<ToolDescriptor>>.sliver(
            about: (service.name, service.toolCount),
            load: () => _services.toolsOf(service.name),
            builder: (context, tools, _) =>
                _Tools(service: service, tools: tools),
          ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcButtonRow(
                label: words.servicesRemove,
                icon: FcIcon.delete,
                destructive: true,
                onPressed: () => unawaited(_remove()),
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }

  void _toggle(McpServer service, String agentId, Iterable<String> all) {
    final next = {...service.agentIds ?? all};
    if (!next.remove(agentId)) next.add(agentId);
    // Everybody is said as "no list", so that new agents are included.
    final everybody = next.containsAll(all);
    unawaited(
      _draft.want(service.copyWith(agentIds: () => everybody ? null : next)),
    );
  }
}

/// What the service offers, in its own words.
class _Tools extends StatelessWidget {
  const _Tools({required this.service, required this.tools});

  final McpServer service;
  final List<ToolDescriptor> tools;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    if (tools.isEmpty) return const SliverToBoxAdapter();
    return FcSliverSection(
      header: words.servicesTools,
      footer: words.servicesToolsText,
      itemCount: tools.length,
      itemBuilder: (context, index) {
        final descriptor = tools[index];
        return FcRow(
          title: serviceToolTitle(descriptor.name, service.name),
          subtitle: descriptor.description.isEmpty
              ? null
              : words.revealed(descriptor.description),
          maxSubtitleLines: 3,
        );
      },
    );
  }
}
