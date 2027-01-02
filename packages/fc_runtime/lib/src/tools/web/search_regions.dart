import 'web_region.dart';

/// How the search services name the region of a phone. Each of them refuses or
/// misreads what is not in its own list, so what is missing there is not sent.
extension SearchRegions on WebRegion {
  /// The parameter `kl` of DuckDuckGo, a country with one of its languages.
  String? get duckDuckGo => language == 'ar'
      ? 'xa-ar'
      : _duckDuckGo[language == 'nb' || language == 'nn' ? 'no-$country' : tag];

  /// The country and the language for Brave, which takes the United States and
  /// English when it hears nothing.
  Map<String, String> get brave => language == null
      ? const {}
      : {
          'country': _braveCountries.contains(country) ? country! : 'ALL',
          'search_lang': ?_braveLanguage,
        };

  String? get _braveLanguage => switch (language) {
    'pt' => country == 'BR' ? 'pt-br' : 'pt-pt',
    'zh' => isTraditionalChinese ? 'zh-hant' : 'zh-hans',
    'no' || 'nn' => 'nb',
    final other => _braveLanguages.contains(other) ? other : null,
  };

  /// The country for Tavily, which knows them by their English names.
  String? get tavily => _tavilyCountries[country];
}

const Map<String, String> _duckDuckGo = {
  'es-AR': 'ar-es', 'en-AU': 'au-en', 'de-AT': 'at-de', 'fr-BE': 'be-fr', //
  'nl-BE': 'be-nl', 'pt-BR': 'br-pt', 'bg-BG': 'bg-bg', 'en-CA': 'ca-en', //
  'fr-CA': 'ca-fr', 'es-CL': 'cl-es', 'zh-CN': 'cn-zh', 'es-CO': 'co-es', //
  'hr-HR': 'hr-hr', 'cs-CZ': 'cz-cs', 'da-DK': 'dk-da', 'et-EE': 'ee-et', //
  'fi-FI': 'fi-fi', 'fr-FR': 'fr-fr', 'de-DE': 'de-de', 'el-GR': 'gr-el', //
  'zh-HK': 'hk-tzh', 'hu-HU': 'hu-hu', 'is-IS': 'is-is', 'en-IN': 'in-en', //
  'en-ID': 'id-en', 'en-IE': 'ie-en', 'en-IL': 'il-en', 'it-IT': 'it-it', //
  'ja-JP': 'jp-jp', 'ko-KR': 'kr-kr', 'lv-LV': 'lv-lv', 'lt-LT': 'lt-lt', //
  'en-MY': 'my-en', 'es-MX': 'mx-es', 'nl-NL': 'nl-nl', 'en-NZ': 'nz-en', //
  'no-NO': 'no-no', 'en-PK': 'pk-en', 'es-PE': 'pe-es', 'en-PH': 'ph-en', //
  'pl-PL': 'pl-pl', 'pt-PT': 'pt-pt', 'ro-RO': 'ro-ro', 'ru-RU': 'ru-ru', //
  'en-SG': 'sg-en', 'sk-SK': 'sk-sk', 'sl-SI': 'sl-sl', 'en-ZA': 'za-en', //
  'ca-ES': 'es-ca', 'es-ES': 'es-es', 'sv-SE': 'se-sv', 'de-CH': 'ch-de', //
  'fr-CH': 'ch-fr', 'zh-TW': 'tw-tzh', 'en-TH': 'th-en', 'tr-TR': 'tr-tr', //
  'en-US': 'us-en', 'es-US': 'us-es', 'uk-UA': 'ua-uk', 'en-GB': 'uk-en', //
  'en-VN': 'vn-en',
};

const Set<String> _braveCountries = {
  'AR', 'AU', 'AT', 'BE', 'BR', 'CA', 'CL', 'DK', 'FI', 'FR', 'DE', 'GR', //
  'HK', 'IN', 'ID', 'IT', 'JP', 'KR', 'MY', 'MX', 'NL', 'NZ', 'NO', 'CN', //
  'PL', 'PT', 'PH', 'RU', 'SA', 'ZA', 'ES', 'SE', 'CH', 'TW', 'TR', 'GB', //
  'US',
};

const Set<String> _braveLanguages = {
  'ar', 'eu', 'bn', 'bg', 'ca', 'hr', 'cs', 'da', 'nl', 'en', 'et', 'fi', //
  'fr', 'gl', 'de', 'el', 'gu', 'he', 'hi', 'hu', 'is', 'it', 'ja', 'kn', //
  'ko', 'lv', 'lt', 'ms', 'ml', 'mr', 'nb', 'pl', 'pa', 'ro', 'ru', 'sr', //
  'sk', 'sl', 'es', 'sv', 'ta', 'te', 'th', 'tr', 'uk', 'vi',
};

const Map<String, String> _tavilyCountries = {
  'AF': 'afghanistan', 'AL': 'albania', 'DZ': 'algeria', 'AD': 'andorra', //
  'AO': 'angola', 'AR': 'argentina', 'AM': 'armenia', 'AU': 'australia', //
  'AT': 'austria', 'AZ': 'azerbaijan', 'BS': 'bahamas', 'BH': 'bahrain', //
  'BD': 'bangladesh', 'BB': 'barbados', 'BY': 'belarus', 'BE': 'belgium', //
  'BZ': 'belize', 'BJ': 'benin', 'BT': 'bhutan', 'BO': 'bolivia', //
  'BA': 'bosnia and herzegovina', 'BW': 'botswana', 'BR': 'brazil', //
  'BN': 'brunei', 'BG': 'bulgaria', 'BF': 'burkina faso', 'BI': 'burundi', //
  'KH': 'cambodia', 'CM': 'cameroon', 'CA': 'canada', 'CV': 'cape verde', //
  'CF': 'central african republic', 'TD': 'chad', 'CL': 'chile', //
  'CN': 'china', 'CO': 'colombia', 'KM': 'comoros', 'CG': 'congo', //
  'CR': 'costa rica', 'HR': 'croatia', 'CU': 'cuba', 'CY': 'cyprus', //
  'CZ': 'czech republic', 'DK': 'denmark', 'DJ': 'djibouti', //
  'DO': 'dominican republic', 'EC': 'ecuador', 'EG': 'egypt', //
  'SV': 'el salvador', 'GQ': 'equatorial guinea', 'ER': 'eritrea', //
  'EE': 'estonia', 'ET': 'ethiopia', 'FJ': 'fiji', 'FI': 'finland', //
  'FR': 'france', 'GA': 'gabon', 'GM': 'gambia', 'GE': 'georgia', //
  'DE': 'germany', 'GH': 'ghana', 'GR': 'greece', 'GT': 'guatemala', //
  'GN': 'guinea', 'HT': 'haiti', 'HN': 'honduras', 'HU': 'hungary', //
  'IS': 'iceland', 'IN': 'india', 'ID': 'indonesia', 'IR': 'iran', //
  'IQ': 'iraq', 'IE': 'ireland', 'IL': 'israel', 'IT': 'italy', //
  'JM': 'jamaica', 'JP': 'japan', 'JO': 'jordan', 'KZ': 'kazakhstan', //
  'KE': 'kenya', 'KW': 'kuwait', 'KG': 'kyrgyzstan', 'LV': 'latvia', //
  'LB': 'lebanon', 'LS': 'lesotho', 'LR': 'liberia', 'LY': 'libya', //
  'LI': 'liechtenstein', 'LT': 'lithuania', 'LU': 'luxembourg', //
  'MG': 'madagascar', 'MW': 'malawi', 'MY': 'malaysia', 'MV': 'maldives', //
  'ML': 'mali', 'MT': 'malta', 'MR': 'mauritania', 'MU': 'mauritius', //
  'MX': 'mexico', 'MD': 'moldova', 'MC': 'monaco', 'MN': 'mongolia', //
  'ME': 'montenegro', 'MA': 'morocco', 'MZ': 'mozambique', 'MM': 'myanmar', //
  'NA': 'namibia', 'NP': 'nepal', 'NL': 'netherlands', 'NZ': 'new zealand', //
  'NI': 'nicaragua', 'NE': 'niger', 'NG': 'nigeria', 'KP': 'north korea', //
  'MK': 'north macedonia', 'NO': 'norway', 'OM': 'oman', 'PK': 'pakistan', //
  'PA': 'panama', 'PG': 'papua new guinea', 'PY': 'paraguay', 'PE': 'peru', //
  'PH': 'philippines', 'PL': 'poland', 'PT': 'portugal', 'QA': 'qatar', //
  'RO': 'romania', 'RU': 'russia', 'RW': 'rwanda', 'SA': 'saudi arabia', //
  'SN': 'senegal', 'RS': 'serbia', 'SG': 'singapore', 'SK': 'slovakia', //
  'SI': 'slovenia', 'SO': 'somalia', 'ZA': 'south africa', //
  'KR': 'south korea', 'SS': 'south sudan', 'ES': 'spain', 'LK': 'sri lanka', //
  'SD': 'sudan', 'SE': 'sweden', 'CH': 'switzerland', 'SY': 'syria', //
  'TW': 'taiwan', 'TJ': 'tajikistan', 'TZ': 'tanzania', 'TH': 'thailand', //
  'TG': 'togo', 'TT': 'trinidad and tobago', 'TN': 'tunisia', 'TR': 'turkey', //
  'TM': 'turkmenistan', 'UG': 'uganda', 'UA': 'ukraine', //
  'AE': 'united arab emirates', 'GB': 'united kingdom', //
  'US': 'united states', 'UY': 'uruguay', 'UZ': 'uzbekistan', //
  'VE': 'venezuela', 'VN': 'vietnam', 'YE': 'yemen', 'ZM': 'zambia', //
  'ZW': 'zimbabwe',
};
