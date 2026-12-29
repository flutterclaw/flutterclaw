import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show Phone, PhoneApp, withPages;
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// The apps of [phone] by their names in the system. Empty when it does not say.
Future<Map<String, PhoneApp>> appsById(Phone phone) async {
  try {
    return {for (final app in withPages(await phone.apps.list())) app.id: app};
  } on Exception {
    return const {};
  }
}

/// Lets the user take one of [apps].
Future<PhoneApp?> chooseApp(BuildContext context, List<PhoneApp> apps) =>
    showFcSheet<PhoneApp>(
      context,
      title: context.words.routinesAppsAdd,
      scrolls: false,
      builder: (_) => _Apps(
        [
          ...apps,
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      ),
    );

class _Apps extends StatefulWidget {
  const _Apps(this.apps);

  final List<PhoneApp> apps;

  @override
  State<_Apps> createState() => _AppsState();
}

class _AppsState extends State<_Apps> {
  String _wanted = '';

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final found = [
      for (final app in widget.apps)
        if (app.name.toLowerCase().contains(_wanted)) app,
    ];
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: FcWidth.of(context).margin,
            ),
            child: FcSearchField(
              hint: words.routinesAppsSearch,
              onChanged: (text) =>
                  setState(() => _wanted = text.trim().toLowerCase()),
            ),
          ),
        ),
        if (found.isEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              children: [FcRow(title: words.routinesAppsNothing)],
            ),
          )
        else
          FcSliverSection(
            itemCount: found.length,
            itemBuilder: (context, index) => FcRow(
              key: ValueKey(found[index].id),
              title: found[index].name,
              disclosure: false,
              onTap: () => Navigator.pop(context, found[index]),
            ),
          ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
