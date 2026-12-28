/// Why a search of the web did not work. `ToolResult.data` of `web_search` has
/// the name of one of these as `problem`.
enum SearchProblem {
  /// The chosen service needs a key, and there is none.
  keyMissing,

  /// The chosen service is a server of the user, and its address is not known.
  serverMissing,

  /// The settings name a service that does not exist.
  serviceUnknown,

  /// The service does not take the key.
  keyRefused,

  /// The account has used up its searches.
  limitReached,

  /// The user's server does not give its results as JSON.
  formatOff,

  /// The service wants to see a person.
  personWanted,

  /// Nobody answered, or the connection failed.
  unreachable,

  /// The service answered with an error, or in a way nobody understands.
  badAnswer,
}
