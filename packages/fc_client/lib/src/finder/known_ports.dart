/// Where Hermes listens unless told otherwise, the more likely one first: the
/// server for apps, and the dashboard, which older versions only had.
const List<int> hermesPorts = [9120, 9119];

/// Where a gateway of OpenClaw listens unless told otherwise.
const int openClawPort = 18789;

/// The API server of Hermes, which other programs use. This app cannot.
const int hermesApiPort = 8642;
