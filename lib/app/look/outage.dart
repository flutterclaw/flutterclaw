import '../../words/words.dart';
import '../services/outside.dart';

/// "From yesterday, 23:10 to today, 7:02, because the phone was off."
String wordsOfOutage(Outage outage, Words words, When when) {
  final from = when.within.full(outage.from);
  final to = when.within.full(outage.to);
  return switch (outage.reason) {
    OutageReason.phoneOff => words.noticeOutagePhone(from, to),
    OutageReason.update => words.noticeOutageUpdate(from, to),
    OutageReason.memory => words.noticeOutageMemory(from, to),
    OutageReason.failure => words.noticeOutageFailure(from, to),
    OutageReason.system => words.noticeOutageSystem(from, to),
    OutageReason.unknown => words.noticeOutageUnknown(from, to),
  };
}
