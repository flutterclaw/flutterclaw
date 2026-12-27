/// Session keys of the OpenClaw protocol: `agent:<agent>:<rest>`.
abstract final class SessionKeys {
  static const String mainKey = 'main';

  static String mainOf(String agentId) => 'agent:$agentId:$mainKey';

  /// The two parts of a full key, or null when [key] is not one.
  static ({String agentId, String rest})? parse(String key) {
    if (!key.startsWith('agent:')) return null;
    final end = key.indexOf(':', 6);
    if (end <= 6 || end == key.length - 1) return null;
    return (agentId: key.substring(6, end), rest: key.substring(end + 1));
  }
}
