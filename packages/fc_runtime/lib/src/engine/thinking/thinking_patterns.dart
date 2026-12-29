/// The ways to ask for more or for no thought, in the 20 languages of the app.
///
/// Where the verb comes first, a request is recognized at the start of a
/// clause, after polite words at most: "I think more people do" is none. Where
/// it comes last, it is recognized at the end of one.
library;

const String _marks = r'[.!?;:,…\n—–(\[\]){}。！？；：，、（）؟،؛।]';

/// The start of a clause and the polite words that may come before a request.
const String _start =
    '(?:^|$_marks)'
    r'[\s*_-]*(?:(?:'
    // English, German, French, Spanish, Portuguese, Italian, Dutch.
    'please|pls|plz|can you|could you|would you|will you|i want you to|'
    r'now|and|so|just|ok|okay|also|hey|but|then|this time|'
    r'bitte|und|jetzt|mal|kannst du|könntest du|dann|'
    r"s'il te pla[iî]t|s'il vous pla[iî]t|stp|svp|peux-tu|pouvez-vous|et|"
    r'alors|maintenant|por favor|porfa|y|ahora|puedes|podrías|'
    r'e|agora|pode|você pode|per favore|perfavore|puoi|ora|adesso|'
    r'alsjeblieft|graag|kun je|en|nu|'
    // Polish, Czech, Russian, Ukrainian.
    r'proszę|prosze|i|a|teraz|prosím|prosim|teď|'
    r'пожалуйста|пож|а|и|теперь|ну|будь ласка|тепер|'
    // Indonesian, Vietnamese, Arabic.
    r'tolong|coba|mohon|dan|sekarang|hãy|bạn|vui lòng|làm ơn|và|'
    r'من فضلك|رجاء|ارجوك|و|الان'
    r')(?![\p{L}\p{M}])[\s,]*)*';

const String _end =
    r'(?=[\s*_]*(?:$|'
    '$_marks))';

/// The end of a clause, or one of [next] after it.
String _endOr(String next) => '(?:$_end|(?=\\s+(?:$next)(?![\\p{L}\\p{M}])))';

RegExp _pattern(String source) => RegExp(source, unicode: true);

/// A verb at the start of a clause.
RegExp _first(String body, String tail) =>
    _pattern('$_start(?:$body)(?![\\p{L}\\p{M}])$tail');

/// A verb at the end of a clause.
RegExp _last(String body, [String tail = _end]) =>
    _pattern('(?<![\\p{L}\\p{M}])(?:$body)$tail');

final RegExp ultrathinkPattern = _pattern(
  r'(?<![\p{L}\p{N}])ultra[- ]?think(?![\p{L}\p{N}])',
);

final List<RegExp> thinkHarderPatterns = [
  // English.
  _first(
    r'think (?:(?:really|very|a bit|a little|much|even|a lot|extra|real) )*'
    '(?:harder|hard|deeply|deeper|carefully|longer)',
    _endOr(
      'about|before|on|over|this|it|first|and|please|then|for|through|to|'
      'here|now',
    ),
  ),
  _first(
    'think (?:(?:a bit|a little|much|some) )?more',
    _endOr(
      'about (?:this|it|that)|on (?:this|it|that)|this time|before|first|'
      'please|carefully',
    ),
  ),
  // German.
  _first(
    'denke? (?:(?:bitte|mal|doch|noch|erst|ganz|dar[üu]ber|drüber) )*'
    '(?:genau|genauer|gründlich|gründlicher|gut|länger|scharf|tiefer) '
    '(?:(?:darüber|drüber) )?nach',
    _end,
  ),
  _first(
    'überlege? (?:(?:bitte|mal|doch|dir das|noch|erst|ganz) )*'
    '(?:genau|genauer|gründlich|gründlicher|gut|länger|in ruhe)',
    _endOr('bevor|und|was|wie|ob'),
  ),
  // French.
  _first(
    '(?:r[ée]fl[ée]chis(?:sez)?)(?:[- ](?:y|bien|encore|un peu))* ?'
    '(?:bien|davantage|plus|longuement|soigneusement|sérieusement|à fond|'
    'profondément|mûrement)',
    _endOr('à|avant|sur|au|aux|et'),
  ),
  // Spanish.
  _first(
    '(?:piensa|piénsalo|piénsa|piense|reflexiona|reflexione)(?: un poco)? '
    '(?:más|bien|mejor|a fondo|detenidamente|profundamente|con cuidado|'
    'con calma)',
    _endOr('en|sobre|antes|esto|y'),
  ),
  // Portuguese.
  _first(
    '(?:pense|pensa|reflita|reflete)(?: um pouco)? '
    '(?:mais|bem|melhor|a fundo|profundamente|com cuidado|com calma)',
    _endOr('em|sobre|antes|nisso|nisto|e'),
  ),
  // Italian.
  _first(
    '(?:pensa|pensaci|ragiona|ragionaci|rifletti|riflettici)(?: un po\'?)? '
    '(?:bene|meglio|di più|a fondo|attentamente|più a lungo)',
    _endOr('a|su|prima|e'),
  ),
  // Dutch.
  _first(
    'denk (?:(?:eens|even|er|hier) )*'
    '(?:goed|beter|langer|diep|dieper|grondig|harder) (?:(?:over|hierover|'
    'erover) )?na',
    _end,
  ),
  // Polish.
  _first(
    '(?:pomyśl|przemyśl)(?: to| nad tym)? '
    '(?:dłużej|dokładnie|dobrze|głębiej|uważnie|porządnie|mocniej)|'
    'zastanów się(?: nad tym)? (?:dobrze|dokładnie|dłużej|porządnie|'
    'głębiej|uważnie)',
    _endOr('nad|zanim|i'),
  ),
  // Czech.
  _first(
    '(?:(?:dobře|pořádně|důkladně) (?:se )?(?:zamysli|promysli|přemýšlej))|'
    '(?:přemýšlej|zamysli se|promysli to) (?:víc|více|důkladně|pořádně|'
    'dobře|hlouběji|déle)',
    _endOr('nad|o|než|a'),
  ),
  // Russian.
  _first(
    '(?:подумай(?:те)?|обдумай(?:те)?)(?: (?:еще|над этим))* '
    '(?:хорошенько|получше|подольше|поглубже|тщательно|внимательно|'
    'как следует|глубже|хорошо|лучше)',
    _endOr('над|о|об|перед|прежде|и'),
  ),
  // Ukrainian.
  _first(
    '(?:подумай(?:те)?|обдумай(?:те)?)(?: (?:ще|над цим))* '
    '(?:добре|краще|ретельно|уважно|як слід|довше|глибше)',
    _endOr('над|про|перш|перед|і'),
  ),
  // Indonesian.
  _first(
    '(?:pikirkan|pikirkanlah|pikir|berpikirlah|fikirkan) (?:ini )?'
    '(?:baik-baik|dengan (?:matang|cermat|teliti|seksama|saksama)|'
    'lebih (?:dalam|matang|lama|keras)|matang-matang)',
    _endOr('sebelum|tentang|dan|dulu|ya'),
  ),
  // Vietnamese.
  _first(
    '(?:suy nghĩ|nghĩ) (?:thật )?(?:kỹ|kĩ|sâu|cẩn thận)(?: hơn)?',
    _endOr('về|trước|rồi|nhé|đi|và'),
  ),
  // Arabic.
  _first(
    'فكر(?:ي)? (?:جيدا|اكثر|بعمق|مليا|بتمعن|بتعمق|بدقة)',
    _endOr('في|قبل|ثم'),
  ),
  // Turkish.
  _last(
    '(?:daha (?:fazla|çok|uzun|derin|derinlemesine)|iyice|iyi|dikkatlice|'
    'derinlemesine|uzun uzun) düşün(?:ün|üver)?',
    _endOr('lütfen|ve|de'),
  ),
  // Japanese, which writes no spaces between its words.
  _pattern(
    '(?:よく|じっくり|深く|しっかり|もっと|慎重に)(?:と)?考えて'
    '(?:みて)?(?:ください|下さい|くれ|ね|よ)?(?:$_end|(?=から|回答|答え))',
  ),
  // Korean.
  _last(
    r'(?:잘|깊이|깊게|더|곰곰이|신중하게|신중히|차근차근)\s*생각(?:해|을 해)'
        r'(?:\s*(?:줘|주세요|봐|보세요|봐줘|보고))?',
    '(?:$_end|(?= 답| 대답))',
  ),
  // Hindi.
  _last(
    '(?:ध्यान से|अच्छे से|अच्छी तरह(?: से)?|गहराई से|और|ज़्यादा|ज्यादा) '
    '(?:सोचो|सोचिए|सोचिये|सोचें|सोच कर|सोचकर)',
    _endOr('बताओ|बताइए|जवाब|और'),
  ),
  // Thai, which writes no spaces between its words.
  _pattern(r'คิดให้(?:ดี|รอบคอบ|ละเอียด|ลึกซึ้ง|ถี่ถ้วน|มากขึ้น)(?:\s*ๆ)?'),
  // Chinese, simplified and traditional.
  _pattern(
    '(?:^|$_marks)'
    r'\s*(?:(?:请|請|你|您|再|帮我|幫我|麻烦|麻煩|先|务必|務必|这次|這次)\s*)*'
    '(?:仔细想|仔细思考|仔細想|仔細思考|认真想|认真思考|認真想|認真思考|深入思考|深入想|'
    '好好想|好好思考|多想想|多思考|深度思考|想仔细|想仔細)',
  ),
];

final RegExp dontThinkPattern = _pattern(
  [
    // English.
    "$_start(?:don'?t|do not|stop) (?:over)?think(?:ing)?"
        '(?: (?:about (?:it|this|that)|too (?:much|hard|long)|so (?:much|hard)|'
        'this time))*$_end',
    '${_start}no (?:need to think|thinking)(?: (?:needed|required|necessary|'
        'this time))?$_end',
    '${_start}without thinking$_end',
    // German.
    '${_start}denke? (?:bitte )?nicht (?:(?:lange|viel|groß) )?'
        '(?:(?:darüber|drüber) )?nach$_end',
    '${_start}antworte ohne (?:lange )?(?:nachzudenken|zu überlegen)$_end',
    // French.
    '${_start}ne r[ée]fl[ée]chis(?:sez)? pas(?: trop| longtemps)?$_end',
    '$_start(?:r[ée]ponds|r[ée]pondez) sans r[ée]fl[ée]chir$_end',
    // Spanish and Portuguese.
    '${_start}no (?:pienses|piense)(?: mucho| tanto| demasiado)?$_end',
    '$_start(?:responde|contesta) sin pensar$_end',
    '${_start}não (?:pense|pensa)(?: muito| demais)?$_end',
    '$_start(?:responda|responde) sem pensar$_end',
    // Italian and Dutch.
    '${_start}non pensare(?: troppo)?$_end',
    '${_start}rispondi senza pensare$_end',
    '${_start}denk (?:er )?niet (?:(?:te )?lang )?(?:over )?na$_end',
    '${_start}antwoord zonder na te denken$_end',
    // Polish and Czech.
    '${_start}nie (?:myśl|zastanawiaj się)(?: długo| za dużo)?$_end',
    '${_start}nepřemýšlej(?: moc| dlouho)?$_end',
    // Russian and Ukrainian.
    '$_startне (?:думай|думайте|раздумывай)(?: долго| много)?$_end',
    '$_startотвечай без раздумий$_end',
    '$_startне (?:думай|думайте|роздумуй)(?: довго| багато)?$_end',
    // Indonesian and Vietnamese.
    '$_start(?:(?:tidak|tak|gak|nggak|ga) (?:usah|perlu) '
        '(?:berpikir|mikir|dipikirkan)|jangan (?:terlalu )?(?:berpikir|mikir))'
        '(?: panjang| lama)?$_end',
    '$_start(?:(?:không|khỏi|chẳng) (?:cần|phải) (?:suy nghĩ|nghĩ)|'
        'đừng (?:suy )?nghĩ)$_end',
    // Arabic.
    '$_startلا (?:تفكر(?:ي)?|داعي للتفكير)(?: كثيرا)?$_end',
    // Turkish.
    '(?<![\\p{L}])(?:(?:fazla|çok|hiç) düşünme|düşünmene gerek yok|'
        'düşünmeden (?:cevapla|yanıtla|cevap ver))$_end',
    // Japanese.
    '考え(?:なくて(?:も)?(?:いい|良い|大丈夫)(?:です)?(?:よ)?|'
        'ないで(?:ください|下さい|いい|すぐ)?(?:よ)?)(?:$_end|(?=答え|回答|から))',
    // Korean.
    r'생각(?:하지\s*(?:마|말고|마세요|말아\s*(?:줘|주세요))|'
        r'할\s*필요\s*(?:없어|없어요|없습니다))(?:'
        '$_end|(?= 바로| 그냥| 답| 대답))',
    // Hindi.
    '(?:मत सोचो|मत सोचिए|मत सोचिये|सोचने की (?:ज़रूरत|जरूरत) नहीं(?: है)?)$_end',
    // Thai. "Don't think much" comforts, so it is not one of them.
    r'(?:ไม่ต้องคิด|ไม่ต้องใช้ความคิด|อย่าคิด)(?:\s*(?:นะ|ครับ|ค่ะ|คะ))*'
        r'(?:(?=\s*(?:$|ตอบ))|(?=\s+))',
    // Chinese.
    '(?:^|$_marks)'
        r'\s*(?:请|請|你|您)?\s*(?:不用|不需要|不要|无需|無需|别|別|不必)'
        '(?:深度)?(?:思考|想)(?:了)?(?:$_end|(?=直接|就|快))',
  ].join('|'),
);
