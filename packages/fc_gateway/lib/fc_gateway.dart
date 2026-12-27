/// Lets other programs talk to the agent on this phone, in the protocols of
/// Hermes and OpenClaw.
///
/// See `docs/architecture/hermes.md`, `openclaw.md` and `security.md`.
library;

export 'src/auth/client_record.dart';
export 'src/auth/client_store.dart' show ClientStore, IssuedLogin, RevokeReason;
export 'src/auth/gateway_db.dart';
export 'src/auth/setup_codes.dart';
export 'src/auth/sign_in.dart' show SignInBroker, SignInRequest;
export 'src/context.dart';
export 'src/gateway.dart';
export 'src/live_connections.dart';
export 'src/openclaw/auth/pairing_desk.dart'
    show
        PairingDecision,
        PairingDesk,
        PairingNews,
        PairingReason,
        PairingRequest,
        PairingRequested,
        PairingResolved;
export 'src/openclaw/node/directory.dart';
export 'src/server/network.dart' show LocalAddress, NetworkView, SystemNetworks;
export 'src/settings.dart';
