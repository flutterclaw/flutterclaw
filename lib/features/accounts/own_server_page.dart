import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextCapitalization, TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/address.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/guide_step.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'key_words.dart';
import 'missing_models.dart';

/// The second step for a server of one's own, such as Ollama on a computer.
class OwnServerPage extends ConsumerStatefulWidget {
  const OwnServerPage({
    required this.onConnected,
    this.account,
    this.onClose,
    super.key,
  });

  /// The entry of the list that was chosen, or the server that is being changed.
  final ProviderView? account;

  /// Tells the account, and which of its models had to be replaced.
  final void Function(String providerId, SwappedModels? swapped) onConnected;
  final VoidCallback? onClose;

  @override
  ConsumerState<OwnServerPage> createState() => _OwnServerPageState();
}

class _OwnServerPageState extends ConsumerState<OwnServerPage> with Acting {
  /// The server that is being changed. Null for one that is new.
  late final ProviderView? _old = widget.account?.isCustom ?? false
      ? widget.account
      : null;
  late final _name = TextEditingController(text: _old?.name);
  late final _address = TextEditingController(
    // The address Ollama has by default is this phone, where nothing runs.
    text: _old == null ? '' : '${_old.baseUrl}',
  );
  final _key = TextEditingController();
  Trouble? _trouble;

  /// The key that was sent when [_trouble] came.
  String _sent = '';

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _key.dispose();
    super.dispose();
  }

  void _onTyped(String _) => setState(() => _trouble = null);

  Future<void> _connect() async {
    final read = readAddress(_address.text);
    if (read is! GoodAddress || isBusy()) return;
    final typed = _name.text.trim();
    final name = typed.isNotEmpty
        ? typed
        // Whoever chose Ollama from the list has named it.
        : widget.account?.name ?? read.url.host;
    final key = _key.text.trim();
    final phone = ref.read(thisPhoneProvider);
    setState(() => _trouble = null);
    await act(() async {
      final ProviderView account;
      SwappedModels? swapped;
      try {
        account = await phone.accounts.connectOwn(
          name: name,
          address: read.url,
          key: key.isEmpty ? null : key,
          id: _old?.id,
        );
        if (_old != null) swapped = await swapMissingModels(phone, account.id);
      } on Trouble catch (trouble) {
        if (!mounted) return;
        FcHaptics.failed();
        setState(() {
          _trouble = trouble;
          _sent = key;
        });
        return;
      }
      if (!mounted) return;
      _key.clear();
      FcHaptics.finished();
      widget.onConnected(account.id, swapped);
    });
  }

  String? _addressError(ReadAddress read) => switch (read) {
    AddressWithPassword() => context.words.accountsAddressPassword,
    NoAddress() || GoodAddress() => null,
  };

  String? _addressNote(ReadAddress read) {
    final words = context.words;
    return switch (read) {
      GoodAddress(:final url) when _isThisPhone(url.host) =>
        words.accountsAddressLoopback,
      GoodAddress(:final url, :final isExposed)
          when _old != null && url != _old.baseUrl =>
        [
          words.accountsServerMoved,
          if (isExposed) words.accountsAddressNotPrivate,
        ].join('\n'),
      GoodAddress(isExposed: true) => words.accountsAddressNotPrivate,
      GoodAddress(isPlain: true) => words.accountsAddressPlain,
      _ => null,
    };
  }

  static bool _isThisPhone(String host) =>
      host.toLowerCase() == 'localhost' ||
      host == '::1' ||
      host.startsWith('127.');

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final read = readAddress(_address.text);
    final close = widget.onClose;
    final title = widget.account?.name ?? words.accountsOwnServer;
    final host = switch (read) {
      GoodAddress(:final url) => url.host,
      _ => title,
    };
    final refusal = switch (_trouble) {
      null => null,
      final trouble => words.serverRefusal(trouble, host, key: _sent),
    };
    final refused = refusal == null
        ? null
        : [
            refusal.text,
            if (refusal.quote case final quote?)
              words.accountsCompanySays(host, quote),
          ].join('\n');
    final isAboutKey = refusal?.isAboutKey ?? false;
    final isNew = _old == null;
    final program = isNew ? _Program.of(widget.account) : null;
    return FcPage(
      title: title,
      grouped: true,
      leading: close == null
          ? null
          : FcBarItem(
              id: 'close',
              label: words.appClose,
              icon: FcIcon.close,
              onPressed: close,
            ),
      bottom: BottomAction(
        trouble: isAboutKey ? null : refused,
        child: FcButton(
          label: _old?.isConfigured ?? false
              ? words.appSave
              : words.accountsConnect,
          size: FcButtonSize.large,
          expand: true,
          busy: isBusy(),
          onPressed: read is GoodAddress ? () => unawaited(_connect()) : null,
        ),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: StepHeader(
            providerId: widget.account?.id,
            name: title,
            art: widget.account == null
                ? FcIconView(
                    FcIcon.server,
                    size: FcSpace.x12,
                    color: context.colors.textSecondary,
                  )
                : null,
            title: switch (_old) {
              null => words.accountsConnectOwnServer,
              ProviderView(isConfigured: true) => words.accountsChangeServer,
              ProviderView(:final name) => words.accountsConnectCompany(name),
            },
          ),
        ),
        if (isNew)
          SliverToBoxAdapter(
            child: GuideStep(
              number: 1,
              title: words.accountsServerOpen,
              text: switch (program) {
                _Program.ollama => words.accountsServerOpenOllama,
                _Program.studio => words.accountsServerOpenStudio,
                null => words.accountsServerOpenText,
              },
              children: [
                for (final other in _Program.values)
                  if (program == null || program == other)
                    FcRow(
                      icon: FcIcon.link,
                      title: words.accountsServerHow(other.name),
                      subtitle: Uri.parse(other.guide).host,
                      onTap: () => unawaited(
                        attempt(
                          context,
                          () => ref
                              .read(outsideProvider)
                              .browse(Uri.parse(other.guide)),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        SliverToBoxAdapter(
          child: GuideStep(
            number: isNew ? 2 : null,
            title: words.accountsServerEnter,
            text: switch (program) {
              _Program.ollama => words.accountsServerEnterOllama,
              _Program.studio => words.accountsServerEnterStudio,
              null => words.accountsServerEnterText,
            },
            footer: _addressNote(read) ?? words.accountsAddressHelp,
            children: [
              FcFieldRow(
                label: words.accountsAddressLabel,
                controller: _address,
                hint: 'http://192.168.1.20:11434',
                error: _addressError(read),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                pasteButton: true,
                onChanged: _onTyped,
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: GuideStep(
            number: isNew ? 3 : null,
            title: words.accountsServerMore,
            text: words.accountsServerMoreText,
            footer: _hasKey && !_isSameAddress(read)
                ? words.accountsServerKeyAgain
                : words.accountsKeyStays(host),
            children: [
              FcFieldRow(
                label: words.accountsNameLabel,
                controller: _name,
                hint: words.accountsNameHint,
                textInputAction: TextInputAction.next,
                textCapitalization: TextCapitalization.words,
                onChanged: _onTyped,
              ),
              FcFieldRow(
                label: words.accountsKeyLabel,
                controller: _key,
                hint: _hasKey && _isSameAddress(read)
                    ? words.accountsServerKeyKept
                    : null,
                error: isAboutKey ? refused : null,
                secret: true,
                pasteButton: true,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onChanged: _onTyped,
                onSubmitted: (_) => unawaited(_connect()),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x6)),
      ],
    );
  }

  /// The key was given for one computer and is not sent to another one.
  bool _isSameAddress(ReadAddress read) =>
      read is GoodAddress && read.url.origin == _old?.baseUrl.origin;

  bool get _hasKey => switch (_old) {
    null => false,
    final old => proofOf(old) is ProofKey,
  };
}

/// A program that runs models on a computer at home.
enum _Program {
  ollama('Ollama', 'https://docs.ollama.com/faq'),
  studio(
    'LM Studio',
    'https://lmstudio.ai/docs/developer/core/server/serve-on-network',
  );

  const _Program(this.name, this.guide);

  final String name;

  /// The page that says how to open it to other devices.
  final String guide;

  static _Program? of(ProviderView? account) => account == null
      ? null
      : values
            .where((program) => account.name.contains(program.name))
            .firstOrNull;
}
