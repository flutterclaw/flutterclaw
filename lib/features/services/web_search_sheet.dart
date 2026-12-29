import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/address.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'web_search_words.dart';

/// Asks for the key of [service], or for the address of one's own server, and
/// stores it. Completes with whether something was stored.
Future<bool> setUpSearch(BuildContext context, SearchService service) async {
  final words = context.words;
  final isSaved = await showFcSheet<bool>(
    context,
    title: service.needsKey
        ? words.servicesSearchKeyOf(words.searchService(service))
        : words.servicesSearchOwn,
    initial: 0.9,
    builder: (context) => _SetUp(service),
  );
  return isSaved ?? false;
}

/// Where the companies hand out keys.
Uri? searchKeyPage(SearchService service) => switch (service) {
  SearchService.brave => Uri.https('brave.com', '/search/api/'),
  SearchService.tavily => Uri.https('app.tavily.com'),
  _ => null,
};

class _SetUp extends ConsumerStatefulWidget {
  const _SetUp(this.service);

  final SearchService service;

  @override
  ConsumerState<_SetUp> createState() => _SetUpState();
}

class _SetUpState extends ConsumerState<_SetUp> with Acting {
  late final _text = TextEditingController(
    // A key is never shown again; an address is.
    text: widget.service.needsKey ? '' : '${_web.state.value.server ?? ''}',
  );
  Trouble? _trouble;

  WebSearch get _web => ref.read(thisPhoneProvider).webSearch;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _key => _text.text.trim();

  /// A key is one word; with a space in it, something else was copied.
  bool get _isKey => _key.length >= 8 && !_key.contains(RegExp(r'\s'));

  /// What comes after the path belongs to one search and not to the server.
  Uri? get _address => switch (readAddress(_text.text)) {
    GoodAddress(:final url) when !url.hasQuery && !url.hasFragment => url,
    _ => null,
  };

  bool get _isReady => widget.service.needsKey ? _isKey : _address != null;

  Future<void> _save() async {
    if (!_isReady || isBusy()) return;
    setState(() => _trouble = null);
    await act(() async {
      try {
        widget.service.needsKey
            ? await _web.setKey(widget.service, _key)
            : await _web.setServer(_address);
      } on Trouble catch (trouble) {
        if (!mounted) return;
        FcHaptics.failed();
        setState(() => _trouble = trouble);
        return;
      }
      if (!mounted) return;
      _text.clear();
      Navigator.pop(context, true);
    });
  }

  String? _error(Words words) {
    if (_trouble case final trouble?) {
      return words.searchTrouble(trouble, widget.service);
    }
    if (_key.isEmpty) return null;
    if (widget.service.needsKey) {
      return _key.contains(RegExp(r'\s')) ? words.servicesSearchNotKey : null;
    }
    return switch (readAddress(_text.text)) {
      AddressWithPassword() => words.servicesPassword,
      GoodAddress() when _address == null => words.servicesSearchOnlyServer,
      NoAddress() || GoodAddress() => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final service = widget.service;
    final page = searchKeyPage(service);
    final name = words.searchService(service);
    return ListView(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (page != null)
          FcSection(
            footer: words.servicesSearchGetKeyText(name),
            children: [
              FcRow(
                icon: FcIcon.link,
                title: words.servicesSearchGetKey,
                subtitle: page.host,
                onTap: () => unawaited(
                  attempt(
                    context,
                    () => ref.read(outsideProvider).browse(page),
                  ),
                ),
              ),
            ],
          ),
        FcSection(
          footer: service.needsKey
              ? words.servicesSearchKeyText(name)
              : [
                  words.servicesSearchServerText,
                  if (readAddress(_text.text) case GoodAddress(isExposed: true))
                    words.servicesNotPrivate,
                ].join('\n'),
          children: [
            FcFieldRow(
              label: service.needsKey
                  ? words.servicesSearchKey
                  : words.servicesAddress,
              controller: _text,
              hint: service.needsKey ? null : 'https://search.example.com',
              error: _error(words),
              secret: service.needsKey,
              keyboardType: service.needsKey ? null : TextInputType.url,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              autofocus: !service.needsKey,
              pasteButton: true,
              onChanged: (_) => setState(() => _trouble = null),
              onSubmitted: (_) => unawaited(_save()),
            ),
          ],
        ),
        BottomAction(
          child: FcButton(
            label: words.appSave,
            size: FcButtonSize.large,
            expand: true,
            busy: isBusy(),
            onPressed: _isReady ? () => unawaited(_save()) : null,
          ),
        ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
