/// What pages may not load where the system cannot send them through a proxy
/// (iOS before 17): everything from hosts that are written as addresses, and
/// from names that only exist at home.
///
/// The patterns are for the content rule lists of WebKit, which know no `|` and
/// no counts. WebKit writes addresses in the usual form before it compares them,
/// so `http://2130706433/` is `http://127.0.0.1/` here.
const List<String> homeAddressFilters = [
  '$_start[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+[.]?[:/]',
  '$_start[[]',
  // A name without a dot is one of the router at home.
  '$_start[^./:@]+[:/]',
  '$_start[^/]*[.]localhost[.]?[:/]',
  '$_start[^/]*[.]local[.]?[:/]',
  '$_start[^/]*[.]lan[.]?[:/]',
  '$_start[^/]*[.]internal[.]?[:/]',
  '$_start[^/]*[.]home[.]?[:/]',
  '$_start[^/]*[.]home[.]arpa[.]?[:/]',
];

const String _start = '^[a-z]+://([^/@]*@)?';
