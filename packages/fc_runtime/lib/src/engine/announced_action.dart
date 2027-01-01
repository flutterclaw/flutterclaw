/// Whether an answer ends by saying what the agent does next, although it did
/// nothing: "I'll check your calendar. Let me now read the events."
///
/// Narrow on purpose. "I'll let you know" and "I'll remember that" are good
/// answers, so the last sentence has to say that it happens now. What waits for
/// the user is never taken for an announcement, or the agent would be told to go
/// on with something nobody has agreed to. In a language that is missing here,
/// the answer simply stands.
bool announcesAction(String text) {
  // A long text is an answer, whatever it ends with.
  if (text.length > 400) return false;
  final plain = text
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(RegExp('[*_`]'), '')
      .trim();
  if (_waitsForUser.hasMatch(plain)) return false;
  // "Is that all right? I'll delete them now." asks first.
  if (plain.contains(RegExp('[?？؟]'))) return false;
  final sentence = plain
      .split(_sentenceEnd)
      .lastWhere((part) => part.trim().isNotEmpty, orElse: () => '')
      .trim();
  return // "Now I'll sum it up: two meetings." has said it already.
  !sentence.contains(': ') &&
      !_lasting.hasMatch(sentence) &&
      !_notNow.hasMatch(sentence) &&
      _announcement.hasMatch(sentence);
}

final RegExp _sentenceEnd = RegExp(r'(?<=[.!?…])\s+|\n+');

/// Dart's `\b` only knows the letters of English.
const String _end = r"(?![\p{L}'])";

RegExp _any(List<String> patterns) =>
    RegExp('(?:${patterns.join('|')})', unicode: true);

final RegExp _announcement = RegExp(
  '^(?:(?:ok(?:ay)?|sure|vale|bien|bueno|claro|certo|gut|bon|va bene)[,.:]? )?'
  '(?:${[
    // English
    "(?:now,? )(?:i'll|i will|i'm going to|let me)",
    "(?:i'll|i will|i'm going to|let me) now",
    "(?:i'll|i will|i'm going to|let me) .+ (?:right )?now",
    // Spanish
    '(?:ahora(?: mismo)?,? )(?:voy a|déjame|dejame|permíteme)',
    '(?:voy|déjame|dejame|permíteme) ahora(?: mismo)?',
    '(?:voy a|déjame|dejame|permíteme) .+ ahora(?: mismo)?',
    // Portuguese
    '(?:agora,? )(?:eu )?(?:vou|deixe-me|deixa eu)',
    '(?:eu )?vou agora',
    '(?:eu )?(?:vou|deixe-me|deixa eu) .+ agora(?: mesmo)?',
    // French
    '(?:maintenant,? )je vais',
    'je vais maintenant',
    'je vais .+ maintenant',
    // German
    'jetzt (?:werde|schaue|prüfe|suche|lese|öffne|rufe|hole) ich',
    'ich (?:werde|schaue|prüfe|suche|lese|öffne|rufe|hole) (?:.+ )?jetzt',
    // Italian
    '(?:ora|adesso),? (?:vado a|controllo|cerco|leggo|apro|verifico)',
    '(?:vado|controllo|cerco|leggo|apro|verifico) (?:.+ )?(?:ora|adesso)',
  ].join('|')})$_end',
  unicode: true,
);

/// What the agent does from now on, or stops doing: no step that is missing.
final RegExp _lasting = _any(const [
  r'\b(?:remember|remind|always|every|each|wait|stop|stay|leave|keep|use|answer|reply|know|from now)\b',
  r'(?:recordar|siempre|cada|esperar|parar|dejar|usar|responder|contestar)',
  r'(?:lembrar|sempre|aguardar|deixar|attendre|rappeler|toujours|chaque|répondre)',
  r'(?:merken|erinnern|immer|warten|jeden|jede|aufhören|antworten)',
  r'(?:ricordar|ogni|aspettare|smettere|rispondere)',
]);

/// What the agent does not do, or not yet: "I will not send anything now", "I'll
/// pause here for now".
final RegExp _notNow = _any(const [
  r"\b(?:not|nothing|never|none|nobody|without|hold|skip|pause|postpone|later)\b|n't\b",
  r'\b(?:for|until) (?:right )?now\b',
  // Not the Portuguese "no", which is "in the": "Vou procurar no seu e-mail".
  r'(?<!\b(?:vou|deixe-me|deixa eu)\b.*)\bno\b',
  r'\b(?:nada|nadie|nunca|ning[uú]n|sin|omitir|pausar|más tarde|luego)(?![\p{L}])',
  r'\b(?:por|de) (?:ahora|momento|enquanto)\b|\bpor agora\b',
  r'(?:não|ninguém|nenhum|\bsem\b|mais tarde|depois)',
  r"\b(?:ne|pas|rien|jamais|aucun|sans|plus tard)\b|\bn'|pour (?:l'instant|le moment)",
  r'\b(?:nicht|nichts|nie|kein\w*|niemand\w*|ohne|vorerst|später|erstmal)\b',
  r'\b(?:non|niente|nulla|nessun\w*|senza|più tardi|dopo)(?![\p{L}])|\bper (?:ora|adesso)\b',
]);

final RegExp _waitsForUser = _any(const [
  // Asks for a yes.
  r'\bapprov|\bpermission\b|\bgo-ahead\b|\bsay the word\b|\bsay (?:yes|so)\b',
  // That of the user, and not "I'll go ahead and create it now".
  r"(?<!\b(?:i'll|i will|i'm going to|i am going to|let me)(?: now)? )\bgo ahead\b",
  r'(?:aprueb|aprob|permiso|autoriz|de acuerdo|luz verde)',
  r'(?:aprov|permissão|approuv|autoris|permesso|approva|zustimm|genehmig|freigeb|erlaub)',
  r"\b(?:if|when|once|until|unless|after|as soon as) (?:you|that's ok|this is ok)",
  r'\blet me know\b|\btell me\b|\bconfirm\b',
  r'\b(?:cuando|si|apenas|en cuanto) (?:me|te|lo|quier|quer|est|pued|prefier)',
  r'(?:avísame|avisame|dime|decime|confirma)',
  r'\b(?:quando|se) (?:você|quiser|puder|vuoi|sei|puoi|preferisci)',
  r'(?:me avise|me avisa|me diga|fammi sapere|dimmi|conferma)',
  r'\b(?:quand|si|dès que) (?:tu|vous)|dis-moi|dites-moi',
  r'\b(?:wenn|sobald|falls) (?:du|sie)\b|sag mir|sagen sie|bestätig',
]);
