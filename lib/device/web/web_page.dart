import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import 'shown_page.dart';

/// Shows a page of an agent above everything else in the app.
///
/// [navigator] is asked when it is needed; the window can have gone.
ShowPage showWebPage(NavigatorState? Function() navigator) => (page, end) {
  final state = navigator();
  if (state == null || end.isCancelled) return Future.value(false);
  final route = fcPage<bool>(
    fullscreenDialog: true,
    child: WebPage(page: page),
  ).createRoute(state.context);
  final forget = end.onCancel((_) {
    if (!route.isActive) return;
    // Only a page on top can slide away.
    route.isCurrent ? state.pop(false) : state.removeRoute(route, false);
  });
  return state
      .push(route)
      .then((isDone) => isDone ?? false)
      .whenComplete(forget);
};

/// A web page that an agent cannot go on with alone.
class WebPage extends StatefulWidget {
  const WebPage({required this.page, super.key});

  final ShownPage page;

  @override
  State<WebPage> createState() => _WebPageState();
}

class _WebPageState extends State<WebPage> {
  // Made once: the plugin hands its page to the first widget that is built.
  late final Widget _view = widget.page.view();

  void _end({required bool isDone}) => Navigator.of(context).pop(isDone);

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final page = widget.page;
    final agent = words.revealed(page.askedBy);
    return FcPage(
      title: words.webAskedBy(agent),
      leading: FcBarItem(
        id: 'close',
        label: words.webClose,
        icon: FcIcon.close,
        onPressed: () => _end(isDone: false),
      ),
      items: [
        FcBarItem(
          id: 'done',
          label: words.webDone,
          icon: FcIcon.check,
          prominent: true,
          showLabel: true,
          onPressed: () => _end(isDone: true),
        ),
      ],
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Head(page: page, agent: agent),
            Expanded(child: _view),
          ],
        ),
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head({required this.page, required this.agent});

  final ShownPage page;
  final String agent;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final type = context.type;
    final colors = context.colors;
    final reason = words.revealed(page.reason).trim();
    // Large text would push the page itself out of the window.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.3,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: FcWidth.of(context).margin,
          vertical: FcSpace.x2,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: FcSpace.x1,
          children: [
            ValueListenableBuilder(
              valueListenable: page.address,
              builder: (context, address, _) => _Address(address),
            ),
            if (reason.isNotEmpty)
              WholeWords(words.webReason(reason), style: type.body),
            WholeWords(
              words.webShared(agent),
              style: type.caption.copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the user is about to type a password: the site, and nothing that a page
/// can choose freely.
class _Address extends StatelessWidget {
  const _Address(this.address);

  final Uri? address;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final address = this.address;
    if (address == null) return WholeWords(words.webNowhere);
    final isSecure = address.scheme == 'https';
    return Row(
      spacing: FcSpace.x1,
      children: [
        FcIconView(
          isSecure ? FcIcon.lock : FcIcon.warning,
          label: isSecure ? words.webSecure : null,
        ),
        Flexible(
          child: WholeWords(
            isSecure
                ? siteOf(address)
                : words.appNamed(words.webInsecure, siteOf(address)),
            style: context.type.headline,
          ),
        ),
      ],
    );
  }
}

/// The host of [address]. Of a long one the end is kept, because the end says
/// whose it is.
String siteOf(Uri address) {
  final host = address.host.isEmpty ? address.scheme : address.host;
  final site = address.hasPort ? '$host:${address.port}' : host;
  return site.length > 60 ? '…${site.substring(site.length - 60)}' : site;
}
