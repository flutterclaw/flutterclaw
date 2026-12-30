/// What Hermes and our runtime have an agent begin its answer with when a
/// routine did not get its task done. It is a sign for the program, so no
/// screen shows it.
const String failureSign = '[CRON_FAILURE]';

bool saysItFailed(String answer) => answer.trimLeft().startsWith(failureSign);

/// [answer] as a person reads it.
String withoutFailureSign(String answer) => saysItFailed(answer)
    ? answer.trimLeft().substring(failureSign.length).trimLeft()
    : answer;
