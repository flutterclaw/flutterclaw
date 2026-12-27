import 'dart:math';

/// The middle of a square of about two kilometers around a place, for agents
/// that may know only roughly where the phone is. The same square always gives
/// the same answer, so asking often does not tell more.
({double latitude, double longitude}) coarsePlace(
  double latitude,
  double longitude,
) {
  const step = coarseMeters / 111320;
  final row = _middle(latitude, step).clamp(-90.0, 90.0);
  final width = max(cos(row * pi / 180), 0.01);
  final column = _middle(longitude, step / width).clamp(-180.0, 180.0);
  return (latitude: _tidy(row), longitude: _tidy(column));
}

/// The accuracy such a place has at best.
const double coarseMeters = 2000;

double _middle(double value, double step) =>
    ((value / step).floorToDouble() + 0.5) * step;

double _tidy(double value) => (value * 10000).roundToDouble() / 10000;
