import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/mail.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';

/// What signing in with Google needs: the client of this build, and a browser
/// that comes back to the app at an address of [scheme]. Null when closed.
typedef GoogleSetup = ({
  String clientId,
  Future<Uri?> Function(Uri page, String scheme) show,
});

/// The email accounts of the owner.
final class NodeMail implements Mail {
  NodeMail(this._link, {this._google});

  final NodeLink _link;
  final GoogleSetup? _google;

  late final Mirror<List<MailAccount>> _all = Mirror(const [], _accountsOf);

  List<Mirror<Object?>> get mirrors => [_all];

  static Stream<List<MailAccount>> _accountsOf(LocalNode node) =>
      mirrored(() => List.unmodifiable(node.runtime.mail.accounts), [
        catalogChanges(node, const {Catalog.tools, Catalog.config}),
      ]);

  @override
  Live<List<MailAccount>> get all => _all.live;

  @override
  Future<MailAccount> connect(MailSignUp entered) =>
      _link.change((node) => node.runtime.mail.connect(entered));

  @override
  bool get offersGoogle => _google != null;

  @override
  Future<MailAccount?> signInWithGoogle({String name = ''}) async {
    final setup = _google!;
    final signIn = GoogleSignIn(setup.clientId);
    final back = await setup.show(signIn.page, signIn.scheme);
    final grant = back == null ? null : signIn.grantOf(back);
    return grant == null
        ? null
        : connect(MailSignUp(google: grant, name: name));
  }

  @override
  Future<void> rename(String id, String name) =>
      _link.change((node) => node.runtime.mail.rename(id, name));

  @override
  Future<void> check(String id) =>
      _link.change((node) => node.runtime.mail.check(id));

  @override
  Future<void> remove(String id) =>
      _link.change((node) => node.runtime.mail.remove(id));
}
