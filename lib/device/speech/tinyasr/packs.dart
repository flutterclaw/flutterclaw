/// One file that TinyASR needs, as it lies at Hugging Face.
final class TinyAsrFile {
  const TinyAsrFile(this.name, this.bytes, this.sha256);

  /// Without the ending of the compression.
  final String name;

  /// Of what is downloaded, which is compressed.
  final int bytes;
  final String sha256;

  /// The revision is pinned, so what is there cannot change.
  Uri get uri => Uri.https(
    'huggingface.co',
    '/TelegramMessenger/TinyASR/resolve/'
        '0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models/$name.gz',
  );
}

/// The model for one language of the user.
final class TinyAsrPack {
  const TinyAsrPack(this.model, this.code);

  final TinyAsrFile model;

  /// What the model calls the language.
  final String code;

  int get bytes => model.bytes + tinyAsrVoice.bytes;
}

/// Tells speech from noise, in every language: Silero VAD.
const TinyAsrFile tinyAsrVoice = TinyAsrFile(
  'silero_vad.onnx',
  1936861,
  '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
);

/// The model for the language [tag], such as `es-AR`. Null when there is none.
TinyAsrPack? tinyAsrPackFor(String tag) {
  final [spoken, ...places] = tag.replaceAll('_', '-').toLowerCase().split('-');
  final language = _otherNames[spoken] ?? spoken;
  final model = _models[language];
  if (model == null) return null;
  final ways = _ways[language];
  // Sorani has a name of its own.
  if (spoken == 'ckb') return TinyAsrPack(model, 'ku-Sorani');
  final way = places.map((place) => ways?[place]).nonNulls.firstOrNull;
  return TinyAsrPack(model, way ?? ways?[''] ?? language);
}

/// All languages there is a model for, as BCP 47 tags.
Iterable<String> get tinyAsrLanguages => _models.keys;

const Map<String, String> _otherNames = {
  'ckb': 'ku',
  'cmn': 'zh',
  'in': 'id',
  'iw': 'he',
  'kmr': 'ku',
  'nb': 'no',
};

/// Where a model writes a language in more than one way, by the script or the
/// country in the tag. The empty one counts when the tag says nothing.
const Map<String, Map<String, String>> _ways = {
  'ar': {
    'eg': 'ar-EG',
    'sy': 'ar-Levantine',
    'lb': 'ar-Levantine',
    'jo': 'ar-Levantine',
    'ps': 'ar-Levantine',
    'sa': 'ar-Gulf',
    'ae': 'ar-Gulf',
    'kw': 'ar-Gulf',
    'qa': 'ar-Gulf',
    'bh': 'ar-Gulf',
    'om': 'ar-Gulf',
    'iq': 'ar-IQ',
    'ma': 'ar-MA',
    'dz': 'ar-DZ',
    'tn': 'ar-TN',
    'ly': 'ar-LY',
    'sd': 'ar-SD',
    'ye': 'ar-YE',
    'mr': 'ar-MR',
  },
  'ku': {'': 'ku-Kurmanji', 'arab': 'ku-Sorani', 'iq': 'ku-Sorani'},
  'nn': {'': 'no-Nynorsk'},
  'no': {'': 'no-Bokmål'},
  'sr': {'latn': 'sr_latn'},
  'uz': {'': 'uz-Latn', 'cyrl': 'uz-Cyrl'},
  'zh': {
    '': 'zh-Hans',
    'hans': 'zh-Hans',
    'hant': 'zh-Hant',
    'tw': 'zh-Hant',
    'hk': 'zh-Hant',
    'mo': 'zh-Hant',
  },
};

const _am = TinyAsrFile(
  'am.tzf',
  36730123,
  '51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827',
);
const _ar = TinyAsrFile(
  'ar.tzf',
  31288180,
  'ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3',
);
const _be = TinyAsrFile(
  'be.tzf',
  36771925,
  '550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744',
);
const _bgSrHrBsSlMk = TinyAsrFile(
  'bg-sr-hr-bs-sl-mk.tzf',
  36792910,
  '5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189',
);
const _bn = TinyAsrFile(
  'bn.tzf',
  35834382,
  'acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791',
);
const _el = TinyAsrFile(
  'el.tzf',
  35845004,
  'd3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361',
);
const _enEsItPt = TinyAsrFile(
  'en-es-it-pt.tzf',
  32201841,
  '7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20',
);
const _enKm = TinyAsrFile(
  'en-km.tzf',
  30127841,
  '3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590',
);
const _enRuUk = TinyAsrFile(
  'en-ru-uk.tzf',
  33400935,
  '5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53',
);
const _fa = TinyAsrFile(
  'fa.tzf',
  35815690,
  '88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f',
);
const _frDe = TinyAsrFile(
  'fr-de.tzf',
  32274593,
  'bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226',
);
const _guBnPaSiOrAs = TinyAsrFile(
  'gu-bn-pa-si-or-as.tzf',
  38290793,
  '5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d',
);
const _he = TinyAsrFile(
  'he.tzf',
  37799563,
  'dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365',
);
const _hiMrUr = TinyAsrFile(
  'hi-mr-ur.tzf',
  31845582,
  'e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed',
);
const _huFiEt = TinyAsrFile(
  'hu-fi-et.tzf',
  37774766,
  '1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353',
);
const _idMs = TinyAsrFile(
  'id-ms.tzf',
  31307736,
  '5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac',
);
const _ja = TinyAsrFile(
  'ja.tzf',
  38764152,
  'a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7',
);
const _kaHy = TinyAsrFile(
  'ka-hy.tzf',
  36813389,
  '28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b',
);
const _kkKy = TinyAsrFile(
  'kk-ky.tzf',
  37766858,
  '9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12',
);
const _ko = TinyAsrFile(
  'ko.tzf',
  37771646,
  '90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0',
);
const _ku = TinyAsrFile(
  'ku.tzf',
  36787158,
  '142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8',
);
const _ltLv = TinyAsrFile(
  'lt-lv.tzf',
  36807639,
  '908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991',
);
const _mn = TinyAsrFile(
  'mn.tzf',
  36715471,
  '4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295',
);
const _my = TinyAsrFile(
  'my.tzf',
  35838550,
  'd0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce',
);
const _nlSvNoDaIsAf = TinyAsrFile(
  'nl-sv-no-da-is-af.tzf',
  38278216,
  'f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234',
);
const _plCsSk = TinyAsrFile(
  'pl-cs-sk.tzf',
  31813763,
  '66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd',
);
const _roSq = TinyAsrFile(
  'ro-sq.tzf',
  36809390,
  '3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91',
);
const _taTeKnMl = TinyAsrFile(
  'ta-te-kn-ml.tzf',
  38749394,
  '650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853',
);
const _tg = TinyAsrFile(
  'tg.tzf',
  36742394,
  '362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69',
);
const _thLo = TinyAsrFile(
  'th-lo.tzf',
  36804870,
  '0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8',
);
const _tk = TinyAsrFile(
  'tk.tzf',
  36778359,
  '17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967',
);
const _trAz = TinyAsrFile(
  'tr-az.tzf',
  31313496,
  '8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78',
);
const _ttBa = TinyAsrFile(
  'tt-ba.tzf',
  37754681,
  '3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052',
);
const _uz = TinyAsrFile(
  'uz.tzf',
  34192838,
  '28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546',
);
const _vi = TinyAsrFile(
  'vi.tzf',
  36794068,
  '57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe',
);
const _yue = TinyAsrFile(
  'yue.tzf',
  39728127,
  '8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e',
);
const _zh = TinyAsrFile(
  'zh.tzf',
  37248428,
  '533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59',
);

const Map<String, TinyAsrFile> _models = {
  'af': _nlSvNoDaIsAf,
  'am': _am,
  'ar': _ar,
  'as': _guBnPaSiOrAs,
  'az': _trAz,
  'ba': _ttBa,
  'be': _be,
  'bg': _bgSrHrBsSlMk,
  'bn': _bn,
  'bs': _bgSrHrBsSlMk,
  'cs': _plCsSk,
  'da': _nlSvNoDaIsAf,
  'de': _frDe,
  'el': _el,
  'en': _enRuUk,
  'es': _enEsItPt,
  'et': _huFiEt,
  'fa': _fa,
  'fi': _huFiEt,
  'fr': _frDe,
  'gu': _guBnPaSiOrAs,
  'he': _he,
  'hi': _hiMrUr,
  'hr': _bgSrHrBsSlMk,
  'hu': _huFiEt,
  'hy': _kaHy,
  'id': _idMs,
  'is': _nlSvNoDaIsAf,
  'it': _enEsItPt,
  'ja': _ja,
  'ka': _kaHy,
  'kk': _kkKy,
  'km': _enKm,
  'kn': _taTeKnMl,
  'ko': _ko,
  'ku': _ku,
  'ky': _kkKy,
  'lo': _thLo,
  'lt': _ltLv,
  'lv': _ltLv,
  'mk': _bgSrHrBsSlMk,
  'ml': _taTeKnMl,
  'mn': _mn,
  'mr': _hiMrUr,
  'ms': _idMs,
  'my': _my,
  'nl': _nlSvNoDaIsAf,
  'nn': _nlSvNoDaIsAf,
  'no': _nlSvNoDaIsAf,
  'or': _guBnPaSiOrAs,
  'pa': _guBnPaSiOrAs,
  'pl': _plCsSk,
  'pt': _enEsItPt,
  'ro': _roSq,
  'ru': _enRuUk,
  'si': _guBnPaSiOrAs,
  'sk': _plCsSk,
  'sl': _bgSrHrBsSlMk,
  'sq': _roSq,
  'sr': _bgSrHrBsSlMk,
  'sv': _nlSvNoDaIsAf,
  'ta': _taTeKnMl,
  'te': _taTeKnMl,
  'tg': _tg,
  'th': _thLo,
  'tk': _tk,
  'tr': _trAz,
  'tt': _ttBa,
  'uk': _enRuUk,
  'ur': _hiMrUr,
  'uz': _uz,
  'vi': _vi,
  'yue': _yue,
  'zh': _zh,
};
