import 'package:flutter/foundation.dart' show immutable;

import 'cover.dart';
import 'spot.dart';

export 'cover.dart';
export 'spot.dart';

/// What the app consists of.
enum Destination {
  chats,

  /// This phone, which serves everybody else.
  server,
  routines,
  agents,

  /// Only on iOS.
  search,
}

/// Where a page stands: in a destination or in a cover, and how many pages lie
/// below it. The list of a destination has [depth] 0.
@immutable
final class Standing {
  const Standing.inDestination(Destination this.destination, this.depth)
    : cover = null;
  const Standing.inCover(int this.cover, this.depth) : destination = null;

  final Destination? destination;

  /// Position in [Place.covers].
  final int? cover;
  final int depth;

  /// Where a page opened from this one stands.
  Standing get next => switch (cover) {
    final cover? => Standing.inCover(cover, depth + 1),
    null => Standing.inDestination(destination!, depth + 1),
  };

  @override
  bool operator ==(Object other) =>
      other is Standing &&
      other.destination == destination &&
      other.cover == cover &&
      other.depth == depth;

  @override
  int get hashCode => Object.hash(destination, cover, depth);
}

/// Where the user is: which destination, what is open in each of them, and what
/// lies over all of it.
@immutable
final class Place {
  const Place({
    this.destination = Destination.chats,
    this.trails = const {},
    this.covers = const [],
  });

  /// Reads what [toUri] wrote. What this version does not know is left out.
  factory Place.fromUri(Uri uri) {
    // Not `pathSegments`, which would decode the arguments too early.
    final path = uri.path.split('/').where((part) => part.isNotEmpty);
    // `flutterclaw://inbox` is written in shortcuts and notifications.
    final isInbox = path.firstOrNull == const InboxSpot().name;
    final destination = isInbox
        ? Destination.chats
        : Destination.values.asNameMap()[path.firstOrNull];
    final more = uri.queryParametersAll;
    return Place(
      destination: destination ?? Destination.chats,
      trails: {
        for (final other in Destination.values)
          other: ?switch (more[other.name]) {
            [final trail, ...] => _readTrail(trail.split('/')),
            _ => null,
          },
        ?destination: _readTrail([...path.skip(isInbox ? 0 : 1)]),
      },
      covers: [
        for (final cover in more['over'] ?? const <String>[])
          ?_readCover(cover.split('/')),
      ],
    );
  }

  /// What waits for the user, on top of the chats.
  static const Place inbox = Place(
    trails: {
      Destination.chats: [InboxSpot()],
    },
  );

  final Destination destination;

  /// The pages opened in each destination, the top one last.
  final Map<Destination, List<Spot>> trails;

  /// The top one last.
  final List<Cover> covers;

  List<Spot> trailOf(Destination destination) =>
      trails[destination] ?? const [];

  /// The page opened from the one at [standing], if any.
  Spot? openedFrom(Standing standing) {
    final trail = _trailAt(standing);
    return standing.depth < trail.length ? trail[standing.depth] : null;
  }

  /// The page in front. Null for the first one of a destination or a cover.
  Spot? get front => _trailAt(top).lastOrNull;

  /// Where the page in front stands.
  Standing get top => covers.isEmpty
      ? Standing.inDestination(destination, trailOf(destination).length)
      : Standing.inCover(covers.length - 1, covers.last.trail.length);

  List<Spot> _trailAt(Standing standing) => switch (standing) {
    Standing(:final destination?) => trailOf(destination),
    Standing(:final cover?) when cover < covers.length => covers[cover].trail,
    _ => const [],
  };

  Place _withTrailAt(Standing standing, List<Spot> trail) => switch (standing) {
    Standing(:final destination?) => Place(
      destination: this.destination,
      trails: {...trails, destination: List.unmodifiable(trail)},
      covers: covers,
    ),
    Standing(:final cover?) when cover < covers.length => Place(
      destination: destination,
      trails: trails,
      covers: [...covers]
        ..[cover] = covers[cover].withTrail(List.unmodifiable(trail)),
    ),
    _ => this,
  };

  /// Opens [spot] from the page at [standing], in place of what was opened from
  /// there before.
  Place opened(Spot spot, {required Standing from}) =>
      _withTrailAt(from, [..._trailAt(from).take(from.depth), spot]);

  /// Without the page at [standing] and those above it.
  Place closed(Standing standing) => standing.depth == 0
      ? switch (standing.cover) {
          final cover? => uncovered(cover),
          null => this,
        }
      : _withTrailAt(standing, [
          ..._trailAt(standing).take(standing.depth - 1),
        ]);

  /// With [to] wherever [from] was. The first message of a chat gives it another
  /// name, for example.
  Place renamed(Spot from, Spot to) {
    List<Spot> next(List<Spot> trail) => trail.contains(from)
        ? List.unmodifiable([
            for (final spot in trail) spot == from ? to : spot,
          ])
        : trail;
    return Place(
      destination: destination,
      trails: {
        for (final MapEntry(:key, :value) in trails.entries) key: next(value),
      },
      covers: [for (final cover in covers) cover.withTrail(next(cover.trail))],
    );
  }

  /// With another destination on the screen, and its pages if [trail] is given.
  Place at(Destination destination, [List<Spot>? trail]) => Place(
    destination: destination,
    trails: {
      ...trails,
      if (trail != null) destination: List.unmodifiable(trail),
    },
    covers: covers,
  );

  Place covered(Cover cover) => Place(
    destination: destination,
    trails: trails,
    covers: [...covers, cover],
  );

  /// Without the cover at [index] and those above it.
  Place uncovered([int index = 0]) => Place(
    destination: destination,
    trails: trails,
    covers: [...covers.take(index)],
  );

  /// The place that comes back after the system has ended the app.
  Place get restored => Place(
    destination: destination,
    trails: trails,
    covers: [...covers.takeWhile((cover) => cover.isRestored)],
  );

  /// `/chats/chat,phone,main,42?agents=agent,phone,main&over=settings/machines`
  Uri toUri() => Uri(
    path: [
      '',
      destination.name,
      ..._writeTrail(trailOf(destination)),
    ].join('/'),
    queryParameters: {
      for (final MapEntry(key: other, value: trail) in trails.entries)
        if (other != destination && trail.isNotEmpty)
          other.name: _writeTrail(trail).join('/'),
      if (covers.isNotEmpty)
        'over': [
          for (final cover in covers)
            [
              _write(cover.name, cover.arguments),
              ..._writeTrail(cover.trail),
            ].join('/'),
        ],
    }.nullIfEmpty,
  );

  static List<String> _writeTrail(List<Spot> trail) => [
    for (final spot in trail) _write(spot.name, spot.arguments),
  ];

  /// Arguments may contain anything, also commas and slashes.
  static String _write(String name, List<String> arguments) =>
      [name, for (final part in arguments) Uri.encodeComponent(part)].join(',');

  static List<Spot> _readTrail(List<String> parts) => [
    for (final part in parts)
      if (_read(part) case (final name, final arguments)?)
        ?Spot.parse(name, arguments),
  ];

  static Cover? _readCover(List<String> parts) => switch (_read(parts.first)) {
    (final name, final arguments) => Cover.parse(
      name,
      arguments,
      _readTrail(parts.sublist(1)),
    ),
    null => null,
  };

  static (String, List<String>)? _read(String part) {
    final [name, ...arguments] = part.split(',');
    try {
      return (name, [for (final a in arguments) Uri.decodeComponent(a)]);
    } on ArgumentError {
      return null;
    }
  }

  @override
  bool operator ==(Object other) => other is Place && other.toUri() == toUri();

  @override
  int get hashCode => toUri().hashCode;

  /// Not the link: what a cover was opened with may be secret.
  @override
  String toString() => 'Place(${destination.name}, $trails, $covers)';
}

extension on Map<String, Object> {
  Map<String, Object>? get nullIfEmpty => isEmpty ? null : this;
}
