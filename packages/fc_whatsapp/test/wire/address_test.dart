import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:test/test.dart';

void main() {
  test('reads people, their devices and groups', () {
    final cases = {
      '34600000000@s.whatsapp.net': const WaAddress('34600000000'),
      '34600000000:12@s.whatsapp.net': const WaAddress(
        '34600000000',
        device: 12,
      ),
      '100000000000001:3@lid': const WaAddress(
        '100000000000001',
        domain: WaDomain.lid,
        device: 3,
      ),
      '34600000000:99@hosted': const WaAddress(
        '34600000000',
        domain: WaDomain.hosted,
        device: 99,
      ),
      '100000000000001:99@hosted.lid': const WaAddress(
        '100000000000001',
        domain: WaDomain.hostedLid,
        device: 99,
      ),
      '120363000000000001@g.us': const WaAddress(
        '120363000000000001',
        domain: WaDomain.group,
      ),
      '34600000000-1500000000@g.us': const WaAddress(
        '34600000000-1500000000',
        domain: WaDomain.group,
      ),
      'status@broadcast': WaAddress.status,
    };
    cases.forEach((text, address) {
      expect(WaAddress.tryParse(text), address, reason: text);
      expect(address.jid, text);
    });
  });

  test('writes the phone of a person without a device', () {
    final phone = WaAddress.parse('34600000000:0@s.whatsapp.net');
    expect(phone, const WaAddress('34600000000'));
    expect(phone.jid, '34600000000@s.whatsapp.net');
  });

  test('takes the old way to write a number', () {
    expect(
      WaAddress.parse('34600000000@c.us').jid,
      '34600000000@s.whatsapp.net',
    );
  });

  test('refuses what is no address', () {
    for (final text in [
      null,
      '',
      '@',
      'x',
      '@s.whatsapp.net',
      '34600000000@',
      '34600000000@example.org',
      'someone@s.whatsapp.net',
      '34600000000_1@s.whatsapp.net',
      '34600000000:@s.whatsapp.net',
      '34600000000:01@s.whatsapp.net',
      '34600000000:-1@s.whatsapp.net',
      '34600000000: 1@s.whatsapp.net',
      '34600000000:1:2@s.whatsapp.net',
      '34600000000:65536@s.whatsapp.net',
      '34600000000@lid@s.whatsapp.net',
      '34600000000\n@s.whatsapp.net',
      '34600000000@s.whatsapp.net\n',
      '120363000000000001:2@g.us',
      '${'1' * 33}@lid',
      '../../x@g.us',
    ]) {
      expect(WaAddress.tryParse(text), isNull, reason: '$text');
    }
    expect(() => WaAddress.parse('x'), throwsFormatException);
  });

  test('knows what belongs to one person', () {
    final computer = WaAddress.parse('34600000000:12@s.whatsapp.net');
    final hosted = WaAddress.parse('34600000000:99@hosted');
    final lid = WaAddress.parse('34600000000:12@lid');
    expect(computer.isSamePerson(hosted), isTrue);
    expect(computer.isSamePerson(lid), isFalse);
    expect(computer.bare, const WaAddress('34600000000'));
    expect(hosted.bare, const WaAddress('34600000000'));
    expect(computer.bare.withDevice(12), computer);
    expect(hosted.chatId, WaChatId.ofNumber('+34 600 000 000'));
    expect((computer.isPhone, computer.isLid), (true, false));
    expect((lid.isPhone, lid.isLid), (false, true));
  });

  test('knows the assistants of Meta', () {
    expect(WaAddress.parse('13135550002@c.us').isBot, isTrue);
    expect(WaAddress.parse('867051314767696@bot').isBot, isTrue);
    expect(WaAddress.parse('13135550002@lid').isBot, isFalse);
    expect(WaAddress.parse('34600000000@c.us').isBot, isFalse);
  });

  test('keeps the number out of what is logged', () {
    expect('${const WaAddress('34600000000')}', isNot(contains('346')));
  });
}
