import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart';

import '../foundation/metrics.dart';
import '../foundation/theme.dart';

/// Where the destinations of the app are listed.
enum FcNavigation {
  /// Tab bar or navigation bar with the label below the icon.
  bar,

  /// Android in a window that is wide but low: the label beside the icon.
  wideBar,

  /// iOS from 600: tabs in the middle of the top edge.
  topBar,

  /// Android from 600: icons with labels at the start edge.
  rail,

  /// Android from 1200: the rail with its labels beside the icons.
  wideRail,

  /// iOS from 840.
  sidebar;

  bool get atBottom => this == bar || this == wideBar;

  /// Where there is room for more than destinations, such as the settings.
  bool get isAtSide => this == rail || this == wideRail || this == sidebar;

  /// What it takes from the width of the window where we draw it.
  double get width => switch (this) {
    rail => 96,
    wideRail => 220,
    sidebar => 280,
    _ => 0,
  };
}

/// How the app divides its window, derived from the size, the fold and the text
/// size and from nothing else, so that every widget comes to the same answer.
@immutable
final class FcLayout {
  const FcLayout({
    required this.navigation,
    required this.split,
    required this.width,
    this.fold,
  });

  /// Without [sidebar] the user has closed the sidebar of iOS.
  factory FcLayout.resolve({
    required MediaQueryData media,
    required bool apple,
    bool sidebar = true,
  }) {
    final size = media.size;
    final width = FcWidth.forWidth(size.width);
    final low = size.height < _low;
    // 16 is the size of ordinary text; large sizes grow less than small ones.
    final largeText = media.textScaler.scale(16) / 16 > _largeText;
    final fold = _foldOf(media.displayFeatures);
    final tabletop = fold != null && fold.width > fold.height;
    final navigation = switch (width) {
      FcWidth.compact => FcNavigation.bar,
      _ when low && apple => FcNavigation.bar,
      _ when low || (tabletop && !apple) => FcNavigation.wideBar,
      FcWidth.medium => apple ? FcNavigation.topBar : FcNavigation.rail,
      _ when apple => sidebar ? FcNavigation.sidebar : FcNavigation.topBar,
      FcWidth.expanded => FcNavigation.rail,
      FcWidth.large => FcNavigation.wideRail,
    };
    final beside =
        fold != null &&
        !tabletop &&
        fold.left >= _narrowest &&
        size.width - fold.right >= _narrowest;
    return FcLayout(
      navigation: navigation,
      split:
          !largeText &&
          !low &&
          (width == FcWidth.large ||
              beside ||
              width == FcWidth.expanded && navigation != FcNavigation.sidebar),
      width: width,
      fold: beside ? fold : null,
    );
  }

  /// The layout of the window [context] is in.
  static FcLayout of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FcLayoutScope>()?.layout ??
      FcLayout.resolve(
        media: MediaQuery.of(context),
        apple: context.fc.isApple,
      );

  static const double _low = 480;
  static const double _largeText = 1.6;
  static const double _narrowest = 300;

  final FcNavigation navigation;

  /// Whether a list and its detail stand side by side.
  final bool split;

  final FcWidth width;

  /// An upright fold that divides the window in two usable halves, in the
  /// coordinates of the window. Nothing should lie across it.
  final Rect? fold;

  /// A fold that hides something, or that is half open. A flat one is ignored,
  /// like Android's own layouts do.
  static Rect? _foldOf(List<DisplayFeature> features) {
    for (final feature in features) {
      final folds =
          feature.type == DisplayFeatureType.fold ||
          feature.type == DisplayFeatureType.hinge;
      if (folds &&
          (feature.state == DisplayFeatureState.postureHalfOpened ||
              feature.bounds.shortestSide > 0)) {
        return feature.bounds;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is FcLayout &&
      other.navigation == navigation &&
      other.split == split &&
      other.width == width &&
      other.fold == fold;

  @override
  int get hashCode => Object.hash(navigation, split, width, fold);
}

/// The [FcLayout] of the shell above.
class FcLayoutScope extends InheritedWidget {
  const FcLayoutScope({required this.layout, required super.child, super.key});

  final FcLayout layout;

  @override
  bool updateShouldNotify(FcLayoutScope oldWidget) =>
      layout != oldWidget.layout;
}

/// Whether what is below is on the screen and nothing lies over it.
///
/// A route only knows whether it is on top in its own navigator. Whoever builds
/// a navigator inside of a page passes on the answer of that page with this.
class FcActiveScope extends InheritedWidget {
  const FcActiveScope({required this.active, required super.child, super.key});

  final bool active;

  static bool of(BuildContext context) {
    final above =
        context.dependOnInheritedWidgetOfExactType<FcActiveScope>()?.active ??
        true;
    final route = ModalRoute.isCurrentOf(context) ?? true;
    // False for the hidden children of an IndexedStack.
    final shown = Visibility.of(context);
    return above && route && shown;
  }

  @override
  bool updateShouldNotify(FcActiveScope oldWidget) =>
      active != oldWidget.active;
}

/// The place of a page in a window with several panes.
class FcPaneScope extends InheritedWidget {
  const FcPaneScope({
    required this.index,
    required super.child,
    this.start,
    this.width,
    this.split = false,
    this.covers = false,
    this.onBack,
    super.key,
  });

  /// Counted from the start edge.
  final int index;

  /// Distance from the start edge of the window, and width. Null when the page
  /// has the window for itself.
  final double? start;
  final double? width;

  /// Whether other panes are next to it.
  final bool split;

  /// Whether pages here take the place of the tab bar as well.
  final bool covers;

  /// Leaves the page that contains the panes, if it can be left. The first page
  /// of a pane has its back button from this.
  final VoidCallback? onBack;

  static FcPaneScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FcPaneScope>();

  @override
  bool updateShouldNotify(FcPaneScope oldWidget) =>
      index != oldWidget.index ||
      start != oldWidget.start ||
      width != oldWidget.width ||
      split != oldWidget.split ||
      covers != oldWidget.covers ||
      (onBack == null) != (oldWidget.onBack == null);
}

/// Whether this is in the list that has its page beside it.
bool isListOfPanes(BuildContext context) =>
    switch (FcPaneScope.maybeOf(context)) {
      FcPaneScope(index: 0, split: true) => true,
      _ => false,
    };
