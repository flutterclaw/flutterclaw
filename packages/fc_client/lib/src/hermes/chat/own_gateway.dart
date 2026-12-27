import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// The gateway of this app is a Hermes server that keeps some things in another
/// way, and nothing in the protocol tells which.
extension OwnGateway on HermesConnection {
  bool get isOfThisApp =>
      ready?.raw.str('skin_etag')?.startsWith('flutterclaw') ?? false;
}
