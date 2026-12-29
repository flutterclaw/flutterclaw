import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';

import '../../api/cron.dart';
import '../../api/mail.dart';
import '../../kernel/kernel.dart';
import '../../tools/email/known_mails.dart';
import '../../tools/email/mail_ids.dart';
import 'cron_look.dart';

/// The account a routine means with [address], which is the first one when it
/// names none.
MailAccount? mailAccountFor(Kernel kernel, String? address) {
  final accounts = kernel.mail.accounts;
  if (address == null) return accounts.firstOrNull;
  final wanted = address.toLowerCase();
  return accounts
      .where(
        (account) =>
            account.address.toLowerCase() == wanted || account.id == wanted,
      )
      .firstOrNull;
}

/// Asks the inbox for what came since the last look.
///
/// Servers number the messages of a folder, and the number that is next says
/// without any search whether something came. At the first look, and when a
/// server has numbered the folder anew, only that number is noted.
Future<LookResult> lookForMail(
  Kernel kernel,
  MailCame trigger,
  JsonMap? marks,
  CancelToken cancel, {
  Duration longest = const Duration(minutes: 3),
}) async {
  final account = mailAccountFor(kernel, trigger.account);
  if (account == null) {
    return NotSeen(kernel.say('This email account is not there any more.'));
  }
  // A server that says a little now and then would hold the phone awake, and the
  // routine would never look again.
  final limited = cancel.child();
  final limit = Timer(longest, limited.cancel);
  try {
    return await kernel.mail.read(account, limited, (session) async {
      final inbox = (await session.folders())
          .where((folder) => folder.role == FolderRole.inbox)
          .firstOrNull;
      if (inbox == null) throw MailFailure(MailProblem.notFound);
      final open = await session.select(inbox);
      final first = marks?.integer('next');
      final isKnown =
          first != null &&
          marks?.integer('validity') == open.validity &&
          marks?.str('account') == account.id;
      final next = open.nextUid;
      if (isKnown && next == first) return const SameAsBefore();
      final came = isKnown
          ? await session.search(MailQuery(firstUid: first))
          : next == null
          ? [for (final head in await session.newest(1)) head.uid]
          : const <int>[];
      final last = came.fold(0, (most, uid) => uid > most ? uid : most);
      final after = [
        next ?? 0,
        last + 1,
        if (isKnown) first,
      ].reduce((a, b) => a > b ? a : b);
      final fitting = isKnown
          ? await _fitting(session, came, trigger)
          : const <MailHead>[];
      final news = [
        for (final head in fitting.take(_maxNews))
          mailLine(
            head,
            MailId(
              account: account.id,
              folder: inbox.path,
              validity: open.validity,
              uid: head.uid,
            ),
            kernel.host.status.timeZone,
          ),
        if (fitting.length > _maxNews) 'More came than these.',
      ];
      return Arrived(
        marks: {
          'account': account.id,
          'validity': open.validity,
          'next': after,
        },
        news: news.isEmpty ? null : news.join('\n'),
      );
    });
  } on MailFailure catch (failure) {
    return NotSeen(_reasonOf(failure, account, kernel.say));
  } on CancelledException {
    if (cancel.isCancelled) rethrow;
    return NotSeen(
      _reasonOf(MailFailure(MailProblem.noAnswer), account, kernel.say),
    );
  } finally {
    limit.cancel();
    limited.dispose();
  }
}

/// The emails among [uids] that count, the newest first. All that came are
/// looked at: a night of newsletters must not hide the one that is waited for.
Future<List<MailHead>> _fitting(
  ImapSession session,
  List<int> uids,
  MailCame trigger,
) async {
  final fitting = <MailHead>[];
  final all = uids.take(_mostLookedAt).toList();
  for (var from = 0; from < all.length; from += _atOnce) {
    final heads = await session.heads(all.skip(from).take(_atOnce).toList());
    fitting.addAll(heads.where((head) => _fits(head, trigger)));
    if (fitting.length > _maxNews) break;
  }
  return fitting;
}

const int _mostLookedAt = 2000;
const int _atOnce = 100;

/// Of more at once the newest are told.
const int _maxNews = 50;

/// Compared here and not on the server, because servers search for whole words
/// and in one character set or another.
bool _fits(MailHead head, MailCame trigger) {
  bool has(String text, String? part) =>
      part == null || text.toLowerCase().contains(part.toLowerCase());
  return has(peopleIn(head.headers, 'from'), trigger.from) &&
      has(head.headers.subject, trigger.text);
}

String _reasonOf(MailFailure failure, MailAccount account, Phrases say) =>
    switch (failure.problem) {
      MailProblem.unreachable ||
      MailProblem.noAnswer ||
      MailProblem.tryLater => say(
        'The mail server of {address} did not answer.',
        {'address': account.address},
      ),
      _ => say(
        'The email of {address} could not be read. Look at the account in the '
        'settings.',
        {'address': account.address},
      ),
    };
