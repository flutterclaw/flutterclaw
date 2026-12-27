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
import 'service_names.dart';
import 'service_words.dart';

/// Asks for a service, connects it and opens its page.
Future<void> addService(BuildContext context) async {
  String? added;
  await showFcSheet<void>(
    context,
    title: context.words.servicesAdd,
    initial: 0.9,
    builder: (context) => _AddService(onAdded: (name) => added = name),
  );
  if (added case final name? when context.mounted) {
    context.open(ServiceSpot(name));
  }
}

class _AddService extends ConsumerStatefulWidget {
  const _AddService({required this.onAdded});

  final ValueChanged<String> onAdded;

  @override
  ConsumerState<_AddService> createState() => _AddServiceState();
}

class _AddServiceState extends ConsumerState<_AddService> with Acting {
  final _address = TextEditingController();
  final _name = TextEditingController();
  final _key = TextEditingController();
  Trouble? _trouble;

  /// The key that was sent when [_trouble] came.
  String _sent = '';

  @override
  void dispose() {
    _address.dispose();
    _name.dispose();
    _key.dispose();
    super.dispose();
  }

  void _onTyped(String _) => setState(() => _trouble = null);

  Set<String> get _taken => {
    for (final service in ref.read(thisPhoneProvider).services.all.value)
      service.name,
  };

  /// The typed name, or one out of the address, that no other service has.
  String _id(Uri url) {
    final typed = serviceId(_name.text);
    if (typed.isNotEmpty) return typed;
    final host = nameFromHost(url.host);
    return freeId(host.isEmpty ? 'service' : host, _taken);
  }

  Future<void> _add() async {
    final read = readAddress(_address.text);
    if (read is! GoodAddress || isBusy()) return;
    final id = _id(read.url);
    if (_taken.contains(id)) return;
    final key = _key.text.trim();
    setState(() => _trouble = null);
    await act(() async {
      try {
        await ref
            .read(thisPhoneProvider)
            .services
            .save(
              McpServer(name: id, url: read.url),
              credential: key.isEmpty ? null : key,
            );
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
      widget.onAdded(id);
      Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final read = readAddress(_address.text);
    final taken =
        serviceId(_name.text).isNotEmpty &&
        _taken.contains(serviceId(_name.text));
    final suggested = read is GoodAddress ? nameFromHost(read.url.host) : '';
    final trouble = _trouble;
    return ListView(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        FcSection(
          footer: switch (read) {
            GoodAddress(isPlain: true) => words.servicesPlain,
            _ => words.servicesAddressHelp,
          },
          children: [
            FcFieldRow(
              label: words.servicesAddress,
              controller: _address,
              hint: 'https://mcp.example.com/mcp',
              error: trouble != null
                  ? words.serviceTrouble(trouble, key: _sent)
                  : switch (read) {
                      AddressNotPrivate() => words.servicesNotPrivate,
                      AddressWithPassword() => words.servicesPassword,
                      NoAddress() || GoodAddress() => null,
                    },
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              autofocus: true,
              pasteButton: true,
              onChanged: _onTyped,
            ),
            FcFieldRow(
              label: words.servicesName,
              controller: _name,
              hint: suggested.isEmpty
                  ? words.servicesNameHint
                  : serviceTitle(suggested),
              error: taken ? words.servicesNameTaken : null,
              textInputAction: TextInputAction.next,
              onChanged: _onTyped,
            ),
          ],
        ),
        FcSection(
          footer: words.servicesKeyHelp,
          children: [
            FcFieldRow(
              label: words.servicesKey,
              controller: _key,
              secret: true,
              pasteButton: true,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              onChanged: _onTyped,
              onSubmitted: (_) => unawaited(_add()),
            ),
          ],
        ),
        BottomAction(
          child: FcButton(
            label: words.servicesConnect,
            size: FcButtonSize.large,
            expand: true,
            busy: isBusy(),
            onPressed: read is GoodAddress && !taken
                ? () => unawaited(_add())
                : null,
          ),
        ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
