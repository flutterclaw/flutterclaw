import '../pairing/gateway_address.dart';
import 'connect_policy.dart';
import 'connection_status.dart';

/// Goes through the addresses of one gateway.
///
/// It stays with an address that works, also when the connection ends later,
/// and moves on after a failure. A round ends when every address has failed
/// once.
final class AddressRotation {
  AddressRotation(this._addresses);

  final List<GatewayAddress> _addresses;
  int _index = 0;
  int _failures = 0;
  ConnectProblem? _problem;
  bool _mayRecover = false;

  GatewayAddress get current => _addresses[_index];

  /// The gateway answered at [current].
  void succeeded() => _startRound();

  /// Moves on after [end]. Returns null if there is an address left to try in
  /// this round, and otherwise what the round found.
  RoundResult? failed(LinkEnd end) {
    _index = (_index + 1) % _addresses.length;
    _failures++;
    _problem ??= end.problem;
    if (end.problem == null) _mayRecover = true;
    if (_failures < _addresses.length) return null;
    final result = (problem: _problem, mayRecover: _mayRecover);
    _startRound();
    return result;
  }

  void _startRound() {
    _failures = 0;
    _problem = null;
    _mayRecover = false;
  }
}

/// Why no address worked: the first problem a person can solve, if any, and
/// whether another address was only out of reach and may work later.
typedef RoundResult = ({ConnectProblem? problem, bool mayRecover});
