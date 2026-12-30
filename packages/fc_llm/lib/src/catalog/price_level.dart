import '../model/model_info.dart';

/// How much a model costs, for people who do not think in tokens.
enum PriceLevel { free, low, medium, high }

/// The level of [price]. The measure is what a million tokens cost when three of
/// four are read and one is written, the usual mix by which prices are compared:
/// nothing is free, below 2.50 dollars is low, below 7 dollars is medium.
PriceLevel priceLevelOf(ModelPrice price) =>
    switch ((3 * price.input + price.output) / 4) {
      <= 0 => PriceLevel.free,
      < 2.5 => PriceLevel.low,
      < 7 => PriceLevel.medium,
      _ => PriceLevel.high,
    };
