// The pictures of all pages in one program, because every program takes long to
// build. `scripts/ci/language-pictures.sh` runs it for each language.
import 'package:flutter_test/flutter_test.dart' show group;

import 'app/parts/cards_test.dart' as cards;
import 'app/parts/own_address_card_test.dart' as own_addresses;
import 'app/parts/sheets_test.dart' as sheets;
import 'features/accounts/pictures_test.dart' as accounts;
import 'features/agents/pictures_test.dart' as agents;
import 'features/channels/pictures_test.dart' as channels;
import 'features/chat/item_pictures_test.dart' as chat_items;
import 'features/chat/pictures_test.dart' as chat;
import 'features/chats/pictures_test.dart' as chats;
import 'features/email/pictures_test.dart' as email;
import 'features/inbox/pictures_test.dart' as inbox;
import 'features/lending/pictures_test.dart' as lending;
import 'features/machines/pictures_test.dart' as machines;
import 'features/routines/pictures_test.dart' as routines;
import 'features/search/pictures_test.dart' as search;
import 'features/server/pictures_test.dart' as server;
import 'features/services/pictures_test.dart' as services;
import 'features/settings/pictures_test.dart' as settings;
import 'features/talk/pictures_test.dart' as talk;
import 'features/talk/strip_pictures_test.dart' as talk_strip;
import 'features/this_phone/pictures_test.dart' as this_phone;
import 'features/welcome/pictures_test.dart' as welcome;

void main() {
  group('cards', cards.main);
  group('own_addresses', own_addresses.main);
  group('sheets', sheets.main);
  group('accounts', accounts.main);
  group('agents', agents.main);
  group('channels', channels.main);
  group('chat_items', chat_items.main);
  group('chat', chat.main);
  group('chats', chats.main);
  group('email', email.main);
  group('inbox', inbox.main);
  group('lending', lending.main);
  group('machines', machines.main);
  group('routines', routines.main);
  group('search', search.main);
  group('server', server.main);
  group('services', services.main);
  group('settings', settings.main);
  group('talk', talk.main);
  group('talk_strip', talk_strip.main);
  group('this_phone', this_phone.main);
  group('welcome', welcome.main);
}
