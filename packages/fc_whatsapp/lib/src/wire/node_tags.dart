/// The first byte of a value in the binary form of a stanza. A byte that is not
/// here stands for a word of the table.
abstract final class NodeTag {
  static const empty = 0;

  /// The first of four bytes, one for each list of words with two bytes.
  static const dictionary = 236;
  static const interopAddress = 245;
  static const facebookAddress = 246;
  static const deviceAddress = 247;
  static const list8 = 248;
  static const list16 = 249;
  static const address = 250;
  static const hex = 251;
  static const bytes8 = 252;
  static const bytes20 = 253;
  static const bytes32 = 254;
  static const digits = 255;
}

/// The letters that take half a byte each, by their value. The text of digits
/// has no letters for 12 to 14, and 15 fills up the last byte.
const hexLetters = '0123456789ABCDEF';
const digitLetters = '0123456789-.';

/// How many letters fit into the short forms.
const maxPacked = 127;
