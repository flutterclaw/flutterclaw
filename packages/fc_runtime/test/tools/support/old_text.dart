import 'package:fc_mail/fc_mail.dart' show decodeNamed;

/// [text] as an old program stored it. It asks the decoder for every character
/// of one or two bytes, so it knows nothing by itself.
List<int> encodeOld(String text, String charset) {
  final codes = _codes[charset] ??= {
    for (var first = 0xff; first >= 0x80; first--) ...{
      for (var second = 0xfe; second >= 0x40; second--)
        if (decodeNamed([first, second], charset) case final char?
            when char.length == 1)
          char: [first, second],
      if (decodeNamed([first], charset) case final char? when char != '\ufffd')
        char: [first],
    },
  };
  return [
    for (final char in text.split(''))
      if (char.codeUnitAt(0) < 0x80)
        char.codeUnitAt(0)
      else
        ...codes[char] ?? (throw ArgumentError('$char is not in $charset')),
  ];
}

final Map<String, Map<String, List<int>>> _codes = {};

const String japaneseText = '吾輩は猫である。名前はまだ無い。どこで生れたかとんと見当がつかぬ。\n';
const String chineseText = '北京时间今天上午，市民可以在网上申请新的证件，请提前准备好材料。\n';
const String koreanText = '안녕하세요. 오늘은 날씨가 좋습니다. 내일 회의는 열 시에 시작합니다.\n';
const String russianText =
    'Привет, это старый файл. Здесь есть цены и имена.\n';
