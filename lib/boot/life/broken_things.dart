import '../../app/navigation/place.dart';
import '../../app/state/preferences.dart' show Preferences;
import '../../features/accounts/account_facts.dart';
import '../../features/accounts/health_words.dart';
import '../../host/notices/notice_center.dart';
import '../../host/notices/notice_maker.dart' show NoticeMaker;
import '../../local/this_phone.dart' show ChannelView, Live, ProviderView;
import '../../words/words.dart';
import 'standing_news.dart';

/// Notifications about messengers and accounts that wait for the user, each
/// leading to the page where it is mended.
final class BrokenThings {
  BrokenThings({
    required this._channels,
    required this._accounts,
    required this._isVisible,
    required this._preferences,
    required this._notices,
    required this._words,
  });

  final Live<List<ChannelView>> _channels;
  final Live<List<ProviderView>> _accounts;
  final Live<bool> _isVisible;
  final Preferences _preferences;
  final NoticeCenter _notices;
  final Words Function() _words;

  late final _ofChannels = StandingNews<ChannelView>(
    _channels,
    read: standingOfMessengers,
    isVisible: _isVisible,
    known: _preferences.text('notices.messengers'),
    tell: _tellOfMessenger,
    takeBack: (id) => _notices.takeBack(AppNews.messenger, about: id),
  );

  late final _ofAccounts = StandingNews<ProviderView>(
    _accounts,
    read: standingOfAccounts,
    isVisible: _isVisible,
    known: _preferences.text('notices.accounts'),
    tell: _tellOfAccount,
    takeBack: (id) => _notices.takeBack(AppNews.account, about: id),
  );

  void start() {
    _ofChannels.start();
    _ofAccounts.start();
  }

  void _tellOfMessenger(ChannelView channel) => _notices.tell(
    AppNews.messenger,
    about: channel.id,
    title: _words().noticeMessenger(channel.name),
    text: _words().noticeMessengerText,
    place: NoticeMaker.placeOfChannel(channel.id),
  );

  void _tellOfAccount(ProviderView account) {
    final (title, text) = _words().accountProblem(account, healthOf(account));
    _notices.tell(
      AppNews.account,
      about: account.id,
      title: title,
      text: text,
      place: Place(
        covers: [
          SettingsCover([const AccountsSpot(), AccountSpot(account.id)]),
        ],
      ),
    );
  }

  Future<void> close() async {
    await _ofChannels.close();
    await _ofAccounts.close();
  }
}
