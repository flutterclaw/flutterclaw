import 'package:fc_llm/fc_llm.dart';

/// The company of an account. The id of a second one goes on behind a colon.
String companyOf(String account) => account.split(':').first.toLowerCase();

/// Where version 1 sent what was for an account or a model.
final class LegacyAddress {
  const LegacyAddress._(
    this._company,
    this.url, {
    required this.problem,
    required this.isLate,
  });

  /// [written] stood next to an account or a model of [company], unless nothing
  /// did.
  factory LegacyAddress(String company, String? written) {
    final text = written ?? _usual[company] ?? _elsewhere;
    final url = _clean(text);
    return LegacyAddress._(
      company,
      url,
      problem: switch (text) {
        _ when url == null => 'noAddress',
        _ when text.contains('@') => 'password',
        _ when text.contains(RegExp('[?#]')) => 'query',
        _ => null,
      },
      isLate:
          written == null &&
          (_unknownTo200.contains(company) || !_usual.containsKey(company)),
    );
  }

  final String _company;

  /// Without a password, a query or a slash at the end. Null when it is no
  /// address at all.
  final Uri? url;

  /// Why nothing could be sent there as it was written: there is `noAddress`, or
  /// a `password` or a `query` is in it.
  final String? problem;

  /// Whether 2.0.0 did not know it, because nobody had written it down.
  final bool isLate;

  /// Where version 1 found the companies whose address was not stored.
  static const Map<String, String> _usual = {
    'openrouter': 'https://openrouter.ai/api/v1',
    'openai': 'https://api.openai.com/v1',
    'anthropic': 'https://api.anthropic.com',
    'xai': 'https://api.x.ai/v1',
    'google': 'https://generativelanguage.googleapis.com/v1beta/openai',
    'deepseek': 'https://api.deepseek.com/v1',
    'groq': 'https://api.groq.com/openai/v1',
    'ollama': 'https://ollama.com/v1',
    // No screen offered these, but an entry written by hand worked.
    'zhipu': 'https://open.bigmodel.cn/api/paas/v4',
    'volcengine': 'https://ark.cn-beijing.volces.com/api/v3',
    'qwen': 'https://dashscope.aliyuncs.com/compatible-mode/v1',
  };
  static const Set<String> _unknownTo200 = {'zhipu', 'volcengine', 'qwen'};

  /// Where it went for all others, such as `custom` when the field for the
  /// address was left empty.
  static final String _elsewhere = _usual['openai']!;

  /// The host of [company] itself, if version 1 knew it.
  static String? hostOf(String company) => switch (_usual[company]) {
    final address? => Uri.parse(address).host,
    null => null,
  };

  static Uri? _clean(String text) {
    final url = Uri.tryParse(text.trim());
    if (url == null ||
        url.host.isEmpty ||
        !url.isScheme('https') && !url.isScheme('http')) {
      return null;
    }
    final clean = Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
      path: url.path.replaceFirst(RegExp(r'/+$'), ''),
    );
    return RegExp(r'^https?://[^\s@?#]+$').hasMatch('$clean') ? clean : null;
  }

  /// The company of version 2 that lives there. An account can also be a custom
  /// one with a well-known address.
  ProviderInfo? get company {
    final host = url?.host;
    if (host == null || url!.hasPort) return null;
    final id = switch (_company) {
      'google' => 'gemini',
      'ollama' => 'ollama-cloud',
      _ => _company,
    };
    return [
          ...knownProviderInfos.where((info) => info.id == id),
          ...knownProviderInfos.where((info) => info.id != 'chatgpt'),
        ]
        // None of them answers without encryption, however it was written.
        .where((info) => info.baseUrl.isScheme('https'))
        .where((info) => info.baseUrl.host == host)
        .firstOrNull;
  }

  /// The region of Amazon Bedrock that [text] leads to.
  static String? regionIn(String? text) =>
      switch (Uri.tryParse(text?.trim() ?? '')) {
        final url? => bedrockRegionOf(url),
        null => null,
      };
}
