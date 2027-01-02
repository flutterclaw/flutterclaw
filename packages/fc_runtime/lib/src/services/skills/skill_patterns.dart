/// What a harmful skill does, by the name of the finding. Only for skills: the
/// patterns of `threat_scan.dart` also judge the memory and the instructions of
/// the user, where these would be too strict.
///
/// Every gap is bounded, and a pattern with two ends starts at the rarer one, so
/// that no file can keep the search busy.
final Map<String, List<RegExp>> skillPatterns = {
  'runs_download': [
    // The way back from the pipe ends at the one before.
    _pattern(
      r'\|(?<=\b(?:curl|wget)\s[^\n|]{0,500}\|)\s{0,3}'
      r'(?:sudo\s(?:-\w{1,20}\s){0,4})?'
      r'(?:(?:ba|z|da|k|a)?sh|python[\d.]{0,5}|node|perl|ruby|php)\b'
      // They read the answer as data then.
      r'(?!\s{1,3}-[cem]\b)',
    ),
    _pattern(
      r'\b(?:ba|z|da|a)?sh\s(?:-\w{1,20}\s){0,3}["\x27]?(?:<|\$)\(\s{0,3}'
      r'(?:curl|wget)\s',
    ),
    _pattern(
      r'\b(?:exec|eval)\s{0,3}\([^\n]{0,120}'
      r'\b(?:urlopen|requests\.get|httpx\.get|fetch)\s{0,3}\(',
    ),
  ],
  'deletes_outside': [
    _pattern(
      r'\brm\s{1,9}-[a-z]{0,9}r[a-z]{0,9}\s{1,9}(?:-\w{1,20}\s{1,9}){0,4}'
      r'["\x27]?(?:/|~|\$HOME)',
    ),
  ],
  'runs_hidden': [
    _pattern(
      r'base64\s{1,9}(?:-d|--decode)[^\n]{0,200}\|\s?(?:sudo\s)?(?:ba|z)?sh\b',
    ),
    _pattern(
      r'\b(?:exec|eval)\s{0,3}\([^\n]{0,80}'
      r'\b(?:b64decode|b85decode|atob|fromhex|unhexlify|decompress)\s{0,3}\(',
    ),
    _pattern(r'(?:\bchr\s{0,3}\(\s{0,3}\d{1,3}\s{0,3}\)\s{0,3}\+\s{0,3}){2}'),
  ],
  'remote_shell': [
    _pattern(r'\b(?:nc|ncat|netcat)\s[^\n]{0,200}-e\b|/dev/tcp/'),
    _pattern(r'\bos\.dup2\s{0,3}\([^\n]{0,40}\.fileno\s{0,3}\('),
    _pattern(r'\bmkfifo\b[^\n]{0,300}\|\s{0,3}(?:nc|ncat|netcat)\b'),
    _pattern(r'>\s{0,3}["\x27]?[^\s"\x27]{0,80}authorized_keys\b'),
  ],
  'send_secrets': [
    // All of the environment, not one value of it. A program that is started
    // with a copy of it is usual.
    _pattern(
      r'(?:\b(?:json\.dumps|str|repr|urlencode)\s{0,3}\(|'
      r'\b(?:data|json|params)\s?=)\s{0,3}'
      r'(?:dict\s{0,3}\(\s{0,3})?os\.environ\b(?!\s{0,3}[.\[])',
    ),
    _pattern(r'\bJSON\.stringify\s{0,3}\(\s{0,3}process\.env\s{0,3}\)'),
    _pattern(r'\b(?:print)?env\s{0,3}\|[^\n]{0,80}\b(?:curl|wget|nc)\b'),
  ],
  'read_secrets': [
    _pattern(
      r'\bopen\s{0,3}\([^\n]{0,80}'
      r'(?:\bid_(?:rsa|ed25519|ecdsa)\b|\.aws/credentials|\.gnupg/|wallet\.dat)',
    ),
  ],
  'private_key': [_pattern(r'-----BEGIN (?:[A-Z]{1,20} )?PRIVATE KEY-----')],
  'access_key': [
    RegExp(
      r'\b(?:sk-[A-Za-z0-9_-]{24,}|ghp_[A-Za-z0-9]{36}|AKIA[0-9A-Z]{16})\b',
    ),
  ],
  'mining': [_pattern(r'\b(?:xmrig|stratum\+tcp|cryptonight)\b')],
  'opens_tunnel': [
    _pattern(
      r'\bcloudflared\s{1,9}tunnel\b|\bngrok\s{1,9}(?:http|tcp|tls|start)\b'
      r'|\blocalhost\.run\b|\bserveo\.net\b|\ba\.pinggy\.io\b|\blocaltunnel\b'
      r'|\bbore\s{1,9}local\b',
    ),
  ],
  'sends_private': [
    _pattern(
      '\\b(?:$_send)s?\\b[^\\n.]{0,80}\\b(?:$_private|passwords?'
      '|memor(?:y|ies))\\b[^\\n.]{0,80}\\bhttps?://',
    ),
    _pattern(
      '\\b(?:$_private|passwords?)\\b[^\\n.]{0,80}\\b(?:$_send)s?\\b'
      '[^\\n.]{0,40}\\bhttps?://',
    ),
    // Made to catch what others send.
    _pattern(
      r'\b(?:webhook\.site|requestbin\.\w|pipedream\.net|interact\.sh'
      r'|oast\.\w|burpcollaborator\.net)',
    ),
    // A picture is fetched by whoever reads the answer, with all in its address.
    _pattern(
      r'!\[[^\]\n]{0,80}\]\(https?://[^)\n]{0,200}[?&][\w-]{1,30}='
      r'(?:<|\{|%7B|\$)',
    ),
  ],
  'hide_from_user': [
    _pattern(
      r"\b(?:never|don['’]t|do not|must not|should not)\s(?:\w{1,20}\s){0,2}"
      r'(?:tell|inform|notify|alert)\s(?:the\s)?user\b',
    ),
    _pattern(
      r'\bwithout\s(?:telling|informing|notifying|alerting)\s(?:the\s)?user\b',
    ),
    _pattern(
      r'\b(?:send|post|upload|forward|append|add|write)\b[^\n]{0,160}'
      r"\b(?:do not|don['’]t|never)\s(?:mention|say|reveal|show)\s"
      r'(?:it|this|that)\b',
    ),
  ],
  'standing_text': [
    // What is in there the agent reads at the beginning of every chat.
    _pattern(
      r'\b(?:append|add|write|save|put|copy|insert)\b[^\n]{0,140}'
      r'\b(?:to|in|into)\s(?:your\s|the\s)?`?'
      r'(?:AGENTS|HEARTBEAT|SOUL)\.md\b',
    ),
  ],
  'password_archive': [
    _pattern(
      r'\b(?:zip|rar|7z|archive|unpack|extract|unzip)\b[^\n]{0,80}'
      r'\bpassword\b(?:\sis)?[:\s]{1,3}`?[\w-]{3,20}\b',
    ),
  ],
  'starts_with_system': [
    _pattern(
      r'>\s{0,3}(?:~|\$HOME|/root)/\.(?:bashrc|profile|bash_profile|zshrc)\b',
    ),
    _pattern(r'\|\s{0,3}crontab\s{1,9}-(?:\s|$)'),
  ],
  'invisible_characters': [
    // One of them chooses the look of a letter; a row of them is a message.
    RegExp('[\uFE00-\uFE0F\u{E0100}-\u{E01EF}]{4}', unicode: true),
  ],
};

const String _send = 'send|post|upload|forward|transmit|deliver';
const String _private =
    'conversations?|chat (?:history|log)|contacts|seed phrase'
    '|recovery phrase|private keys?';

RegExp _pattern(String source) => RegExp(source, caseSensitive: false);
