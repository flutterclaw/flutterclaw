/// What helps in common apps: where things are, which links lead there, and what
/// is different from what one would expect. Kept to what has been the same for
/// years, because an app changes more often than this one.
///
/// The names on the screen are in the language of the phone, so these notes name
/// places and ids, and words only with "the search" and the like.
String? noteOf(String appId) => _notes[appId];

const Map<String, String> _notes = {
  'com.whatsapp': _whatsApp,
  'com.whatsapp.w4b': _whatsApp,
  'org.telegram.messenger': _telegram,
  'org.telegram.messenger.web': _telegram,
  'com.google.android.gm':
      'url mailto:ana@example.org?subject=Hi&body=Text opens a new mail with '
      'everything filled in; the paper plane at the top sends it. Search is the '
      'field at the top and takes from:, subject:, is:unread, newer_than:7d.',
  'com.android.chrome':
      'Open pages with url instead of typing the address. The menu with three '
      'dots has "find in page". A page can need a moment: wait until a word of it '
      'is there.',
  'com.google.android.apps.maps':
      'url https://www.google.com/maps/search/?api=1&query=pharmacy searches, and '
      'https://www.google.com/maps/dir/?api=1&destination=Main+St+1&travelmode=transit '
      'shows a way (driving, walking, bicycling, transit). The sheet at the '
      'bottom opens with a swipe up.',
  'com.spotify.music':
      'url https://open.spotify.com/search/artist%20song opens the search with '
      'its results. Tapping a song plays it. The bar at the bottom shows what is '
      'playing. Without Premium a playlist plays in any order.',
  'com.google.android.youtube':
      'url https://www.youtube.com/results?search_query=words shows results, and '
      'https://www.youtube.com/watch?v=ID plays a video. Controls appear after '
      'one tap on the video. An ad has a button to skip it after some seconds.',
  'com.google.android.apps.youtube.music':
      'url https://music.youtube.com/search?q=words opens the search. Tapping a '
      'song plays it.',
  'com.instagram.android':
      'url https://www.instagram.com/name/ opens a profile. Messages are behind '
      'the icon at the top right of the first page, search is in the bar at the '
      'bottom. Lists load while scrolling, so wait after each scroll.',
  'com.google.android.apps.messaging':
      'url sms:+15551234567?body=Text opens the chat with the text filled in. The '
      'arrow beside the field sends it.',
  'com.google.android.deskclock':
      'For an alarm or a timer the tool alarm is faster. Tabs at the bottom: '
      'alarm, clock, timer, stopwatch.',
  'com.google.android.calendar':
      'For events the tool calendar is faster. The plus at the bottom right makes '
      'a new one, the name of the month opens the days.',
  'com.google.android.contacts':
      'For looking somebody up the tool contacts is faster. The plus at the '
      'bottom right adds a person.',
  'com.ubercab':
      'Set the destination first, then compare the kinds of rides. Prices and the '
      'button to order are at the bottom; use pay for it, once.',
  'com.android.settings':
      'The search at the top opens another app, so go through the lists. Long '
      'lists hide what you want: scroll with until. On Samsung Wi-Fi is under the '
      'entry for connections, on Pixel under network and internet.',
  'com.android.systemui':
      'Swipe down once more for all switches. A long press on a switch opens its '
      'page in the settings. A notification opens its app, which the user has to '
      'have allowed.',
};

const String _whatsApp =
    'url https://wa.me/15551234567?text=Hello opens the chat of that number with '
    'the text filled in. The chat with a name: the search at the top of the '
    'first page, then the row. Field id entry, button id send. One tick is sent, '
    'two are delivered.';

const String _telegram =
    'url tg://resolve?domain=name opens a person, group or bot by its name. '
    'Search is at the top of the first page. In a chat the field is at the '
    'bottom, and the arrow beside it sends.';
