/// A minute that comes on a 29th of February only.
///
/// Neither Hermes nor OpenClaw knows a job without a time. One that runs only
/// when somebody starts it is stored there as a paused one for this time. Should
/// a server turn it on, as Hermes does when it is started, it still leaves the
/// user alone for years.
const String byHandExpression = '59 23 29 2 *';
