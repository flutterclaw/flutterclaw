import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutterclaw/local/this_phone.dart';

final _now = DateTime(2026, 3, 18, 9, 41);

/// Requests from outside that the common samples do not have.
PairingRequest pairingSample({
  String id = 'pair-7f3a',
  String role = 'operator',
  PairingReason reason = PairingReason.notPaired,
  bool canApprove = true,
  bool canAdminister = false,
  String label = 'OpenClaw for iPad',
}) => PairingRequest(
  id: id,
  device: const DeviceFacts(
    deviceId: 'device-ipad',
    publicKey: 'key',
    platform: 'iPadOS 26.1',
    family: 'iPad',
    model: 'iPad Air',
  ),
  label: label,
  clientMode: 'app',
  role: role,
  scopes: const ['operator.read', 'operator.write'],
  reason: reason,
  isRepair: false,
  address: '100.101.7.20',
  createdAt: _now.subtract(const Duration(minutes: 1)),
  expiresAt: _now.add(const Duration(minutes: 9)),
  canApprove: canApprove,
  canAdminister: canAdminister,
);

NodeSummary helperSample({
  List<String> commands = const [],
  List<String> pending = const [
    'camera.snap',
    'camera.clip',
    'location.get',
    'device.status',
  ],
  DateTime? approvedAt,
}) => NodeSummary(
  nodeId: 'node-tablet',
  name: 'Kitchen tablet',
  platform: 'Android 16',
  isConnected: true,
  commands: commands,
  pendingRequestId: pending.isEmpty ? null : 'node-request-1',
  pendingCommands: pending,
  approvedAt: approvedAt,
);

/// Somebody who may be the user. With [isAnswered] they get answers already.
SenderRequest maybeMeSample({
  bool isAnswered = false,
  String id = 'sender-3',
  bool wasAsked = false,
}) => SenderRequest(
  id: id,
  channel: 'telegram',
  senderId: '99102',
  code: 'M3Q8',
  senderName: 'Ana Paula',
  senderHandle: '@anap',
  mayBeOwner: true,
  isAnswered: isAnswered,
  wasAsked: wasAsked,
  sentAt: _now.subtract(const Duration(minutes: 2)),
  preview: 'Can you remind me in a minute to take the laundry in?',
  createdAt: _now.subtract(const Duration(minutes: 1)),
);

SenderRequest groupSample({String? name = 'Climbing on Tuesdays'}) =>
    SenderRequest(
      id: 'sender-2',
      channel: 'telegram',
      senderId: '-1009911',
      code: 'P4X8',
      senderName: name,
      isGroup: true,
      preview: '',
      createdAt: _now.subtract(const Duration(minutes: 3)),
    );

/// [account] after the company has stopped to take its key.
ProviderView refused(ProviderView account) => ProviderView(
  id: account.id,
  name: account.name,
  baseUrl: account.baseUrl,
  auth: const {ProviderAuth.apiKey},
  isConfigured: true,
  accountLabel: 'sk-…3fA9',
  problem: const LlmException(LlmFailure.auth, 'Invalid key'),
);
