/// The other form of the mobile number [digits], which begins with the code of its
/// country, or null.
///
/// Argentina, Mexico and Brazil mark mobile phones with a digit. WhatsApp keeps it
/// for some accounts and leaves it out for others, and people write it or not. It
/// is the same phone either way.
String? otherFormOfNumber(String digits) {
  for (final (form, mark) in _marked) {
    if (form.firstMatch(digits) case final match?) {
      return '${match[1]}${match[2]!.isEmpty ? mark : ''}${match[3]}';
    }
  }
  return null;
}

final List<(RegExp, String)> _marked = [
  (RegExp(r'^(54)(9?)(\d{10})$'), '9'),
  (RegExp(r'^(52)(1?)(\d{10})$'), '1'),
  // Behind the area. What begins with 2 to 5 without it is a phone in a house.
  (RegExp(r'^(55\d\d)(9?)([6-9]\d{7})$'), '9'),
];
