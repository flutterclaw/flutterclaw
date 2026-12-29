import 'package:meta/meta.dart';

/// Something the tool `screen` may do without another question, as it is kept
/// with the answers of the user.
@immutable
final class ScreenPermission {
  /// Using the app [appId].
  const ScreenPermission.use(this.appId) : person = null, isToSend = false;

  /// Writing in the app [appId], to [person] or, without one, to anybody.
  const ScreenPermission.send(this.appId, {this.person}) : isToSend = true;

  static const String tool = 'screen';

  /// The one that a rule for [toolName] with [scope] stands for, or null.
  static ScreenPermission? of(String toolName, String scope) {
    if (toolName != tool) return null;
    switch (scope.split(' ')) {
      case ['open_app', final app] when app.isNotEmpty:
        return ScreenPermission.use(app);
      case ['send', final app, ...final person] when app.isNotEmpty:
        final name = person.join(' ').trim();
        return ScreenPermission.send(app, person: name.isEmpty ? null : name);
      default:
        return null;
    }
  }

  final String appId;
  final bool isToSend;
  final String? person;

  String get scope =>
      [if (isToSend) 'send' else 'open_app', appId, ?person].join(' ');

  @override
  bool operator ==(Object other) =>
      other is ScreenPermission && other.scope == scope;

  @override
  int get hashCode => scope.hashCode;

  @override
  String toString() => scope;
}
