import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../navigation/app_navigator.dart';

/// The bar of the first page of every destination, so that the settings and the
/// search are always at the same place.
///
/// iOS has the settings at the left and the search among the destinations.
/// Android has both at the right, after what belongs to the page. Where the
/// destinations are listed at the side, the settings are listed below them.
final class HomeBar {
  factory HomeBar.of(BuildContext context, {List<FcBarItem> items = const []}) {
    final words = context.words;
    final settings = FcBarItem(
      id: 'settings',
      label: words.appSettings,
      icon: FcIcon.profile,
      onPressed: () => context.cover(const SettingsCover()),
    );
    final isListed = FcLayout.of(context).navigation.isAtSide;
    if (context.fc.isApple) return HomeBar._(isListed ? null : settings, items);
    return HomeBar._(null, [
      ...items,
      FcBarItem(
        id: 'search',
        label: words.appSearch,
        icon: FcIcon.search,
        onPressed: () => context.cover(const SearchCover()),
      ),
      if (!isListed) settings,
    ]);
  }

  const HomeBar._(this.leading, this.items);

  /// For `FcPage.leading`.
  final FcBarItem? leading;

  /// For `FcPage.items`.
  final List<FcBarItem> items;
}
