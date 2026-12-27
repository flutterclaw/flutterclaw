/// How long the user can be away before the app asks who is there again.
enum LockAfter {
  atOnce(Duration.zero),
  minute(Duration(minutes: 1)),
  quarter(Duration(minutes: 15)),
  hour(Duration(hours: 1));

  const LockAfter(this.time);

  final Duration time;
}
