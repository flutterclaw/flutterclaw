import 'package:fc_core/fc_core.dart';

import 'provider_error.dart';

/// Wordings of a provider that does not want to answer what was asked, in lower
/// case. They follow the table of the Hermes error classifier.
const List<String> _wordings = [
  'flagged for possible cybersecurity risk',
  'trusted access for cyber',
  'violates our usage policies',
  "violates openai's usage policies",
  'potentially violating our usage policy',
  'content violates usage guidelines',
  'your request was flagged by',
  'prompt was flagged by our safety',
  'responses cannot be generated due to safety',
  'rejected as a result of our safety system',
  'rejected by the safety system',
  'blocked due to safety violations',
  'blocked by content filtering policy',
  'request blocked by content filter',
  'request rejected in accordance with our terms of use',
  'claude refused to respond',
  'content_filter',
  'responsibleaipolicyviolation',
  'new_sensitive',
  'content exists risk',
  'data may contain inappropriate content',
  'data_inspection_failed',
  'prompt injection patterns detected',
  // Z.AI in both languages, and Moonshot.
  'potentially unsafe or sensitive content',
  '不安全或敏感内容',
  'rejected because it was considered high risk',
];

const Set<String> _codes = {
  'content_filter',
  'content_policy_violation',
  'image_content_policy_violation',
  'cyber_policy',
  'moderation_blocked',
  'datainspectionfailed',
  'refusal',
  // The word filter of a relay, which answers with a plain 500.
  'sensitive_words_detected',
};

/// Whether a provider refused what was asked, and neither the key nor the form
/// of the request. [text] is the haystack of [error].
///
/// It is said with 400, 403 and 500, so it has to be looked at before the
/// status: a key that is taken for a bad one rests, and its owner is told to
/// sign in again.
bool refusesContent(ProviderError error, String text) =>
    _wordings.any(text.contains) ||
    error.codes.any(_codes.contains) ||
    // OpenRouter names the reason of the provider behind it, in one of two
    // places.
    _codes.contains(error.metadata.str('error_type')?.toLowerCase()) ||
    _codes.contains(error.error.str('error_type')?.toLowerCase()) ||
    // It answers 403 when the moderation of a model objects.
    error.metadata.containsKey('flagged_input');
