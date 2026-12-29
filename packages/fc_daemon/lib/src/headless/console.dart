import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../local_node.dart';

/// Plays the owner of the phone: reads lines such as `sign-in 42` and answers
/// with one JSON object per line, so that a test can hold both ends.
final class Console {
  Console(this._node, {required this._print}) {
    _signIns = _signInRequests.changes.listen((_) => _announceSignIns());
    _pairings = _gateway.pairing.news.listen(_announcePairing);
  }

  static const String help = '''
key [name]          Creates an access key that may do everything.
agent-key [name]    Creates a key for an agent of somebody else.
sign-in <number>    Lets the client in that shows this number.
pair [no]           Lets the OpenClaw device in that waits longest, or not.
node [no]           Allows what the oldest waiting node offers, or not.
setup-code [url]    Makes a code for an OpenClaw app.
approve [choice]    Answers the oldest request of a tool: once, session, always
                    or deny.
answer <text>       Answers the oldest question of the agent.
status              Shows where the gateway listens.
quit                Ends the program.''';

  final LocalNode _node;
  final void Function(String line) _print;
  final Set<String> _announced = {};
  late final StreamSubscription<void> _signIns;
  late final StreamSubscription<void> _pairings;

  GatewayContext get _gateway => _node.gateway.context;
  SignInBroker get _signInRequests => _gateway.signIns;
  InteractionService get _prompts => _node.runtime.interactions;

  Future<void> close() async {
    await _signIns.cancel();
    await _pairings.cancel();
  }

  void say(String what, JsonMap details) =>
      _print(jsonEncode({'event': what, ...details}));

  /// Allows the MCP servers of the configuration that are programs. On a phone
  /// the owner agrees to each on its page. Here it is enough that commands are
  /// allowed at all: whoever can write the configuration can also run one.
  Future<void> allowPrograms() async {
    final mcp = _node.runtime.mcp;
    for (final server in mcp.servers) {
      if (server.state != McpConnectionState.needsConsent) continue;
      try {
        await mcp.saveProgram(server);
        say('mcp-program', {'name': server.name});
      } on RuntimeRefusal catch (refusal) {
        say('error', {'message': '${server.name}: ${refusal.detail}'});
      }
    }
  }

  /// Returns whether to go on.
  Future<bool> run(String line) async {
    final [command, ...rest] = line.trim().split(RegExp(r'\s+'));
    final argument = rest.join(' ');
    try {
      switch (command) {
        case '':
          break;
        case 'quit':
          return false;
        case 'key':
          _createKey(argument.isEmpty ? 'Console' : argument);
        case 'agent-key':
          _createKey(argument.isEmpty ? 'Agent' : argument, isPeer: true);
        case 'sign-in':
          _signIn(argument);
        case 'pair':
          _pair(accepts: argument != 'no');
        case 'node':
          _allowNode(accepts: argument != 'no');
        case 'setup-code':
          _setupCode(argument);
        case 'approve':
          await _approve(argument.isEmpty ? 'once' : argument);
        case 'answer':
          await _answer(argument);
        case 'status':
          status();
        case _:
          say('error', {'message': 'Unknown command', 'commands': help});
      }
    } on Object catch (error) {
      say('error', {'message': '$error'});
    }
    return true;
  }

  void status() {
    final status = _node.gateway.status;
    say('status', {
      'reach': status.reach.name,
      'ports': {
        for (final port in status.ports)
          port.use.name: {
            'port': port.port,
            'addresses': port.addresses,
            'problem': ?port.problem,
          },
      },
    });
  }

  void _createKey(String label, {bool isPeer = false}) {
    final (:client, :token) = _gateway.clients.createKey(
      label: label,
      isPeer: isPeer,
      canAdminister: true,
    );
    say('key', {'id': client.id, 'token': token});
  }

  void _signIn(String number) {
    final request = _signInRequests.waiting
        .where((request) => request.choices.contains(number))
        .firstOrNull;
    final wasLetIn =
        request != null &&
        _signInRequests.approve(
          request.id,
          choice: number,
          canAdminister: true,
        );
    say('signed_in', {'ok': wasLetIn});
  }

  void _pair({required bool accepts}) {
    final desk = _gateway.pairing;
    final request = desk.waiting.firstOrNull;
    if (request == null) {
      return say('error', {'message': 'No device waits'});
    }
    if (accepts) {
      desk.approve(request.id);
    } else {
      desk.deny(request.id);
    }
    say('paired', {'id': request.id, 'ok': accepts});
  }

  /// Answers a node that waits with what it offers.
  void _allowNode({required bool accepts}) {
    final directory = _node.gateway.nodes;
    final node = directory.nodes.where((node) => node.isWaiting).firstOrNull;
    if (node == null) return say('error', {'message': 'No node waits'});
    final id = node.pendingRequestId!;
    accepts ? directory.approve(id) : directory.reject(id);
    say('node', {
      'name': node.name,
      'ok': accepts,
      'commands': node.pendingCommands,
    });
  }

  void _setupCode(String url) {
    final port = _node.gateway.status.ports
        .where((port) => port.use == GatewayPort.openClaw)
        .firstOrNull;
    final address = url.isEmpty ? 'ws://127.0.0.1:${port?.port}' : url;
    final code = _gateway.setupCodes.create(canAdminister: true);
    say('setup_code', {
      'id': code.id,
      'code': code.encode([Uri.parse(address)]),
    });
  }

  Future<void> _approve(String choice) async {
    final prompt = _prompts.open().whereType<ApprovalPrompt>().firstOrNull;
    if (prompt == null) {
      return say('error', {'message': 'Nothing waits for an approval'});
    }
    final status = await _prompts.approve(
      prompt.id,
      ApprovalChoice.values.byName(choice),
      by: Principal.owner,
    );
    say('approved', {'id': prompt.id, 'status': status.name});
  }

  Future<void> _answer(String text) async {
    final prompt = _prompts.open().whereType<ClarifyPrompt>().firstOrNull;
    if (prompt == null) {
      return say('error', {'message': 'The agent asks nothing'});
    }
    final status = await _prompts.answer(prompt.id, {
      for (final question in prompt.questions) question.id: text,
    }, by: Principal.owner);
    say('answered', {'id': prompt.id, 'status': status.name});
  }

  void _announcePairing(PairingNews news) {
    if (news case PairingRequested(:final request)) {
      say('pairing', {
        'id': request.id,
        'label': request.label,
        'role': request.role,
        'scopes': request.scopes,
        'reason': request.reason.token,
        'address': request.address,
      });
    }
  }

  void _announceSignIns() {
    for (final request in _signInRequests.waiting) {
      if (!_announced.add(request.id)) continue;
      say('sign_in', {
        'id': request.id,
        'address': request.address,
        'browser': request.browser,
        'choices': request.choices,
      });
    }
  }
}
