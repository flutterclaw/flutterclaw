import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/json_schema.dart';

/// The other tests rely on the validator to notice mistakes.
void main() {
  final submit = HermesContract.instance.params(
    'prompt.submit',
    isCanonical: true,
  )!;
  const valid = {'session_id': 'a', 'text': 'hi', 'submission_id': 's'};

  test('a valid request has no problems', () {
    expect(submit.problemsOf(valid), isEmpty);
  });

  test('mistakes are found', () {
    for (final wrong in <JsonMap>[
      {...valid, 'surprise': 1},
      {...valid, 'text': 5},
      {'text': 'hi', 'submission_id': 's'},
    ]) {
      expect(submit.problemsOf(wrong), isNotEmpty, reason: '$wrong');
    }
  });

  test('a keyword it does not know is an error', () {
    expect(
      () => JsonSchema(const {'multipleOf': 2}).problemsOf(4),
      throwsUnsupportedError,
    );
  });
}
