/// Markets YouTube Music publishes charts for.
///
/// The list is deliberately short: these are the territories with a full set of
/// editorial charts, so the Home and New tabs stay populated after a switch.
const ariaRegions = <(String, String)>[
  ('US', 'United States'),
  ('GB', 'United Kingdom'),
  ('CA', 'Canada'),
  ('AU', 'Australia'),
  ('NZ', 'New Zealand'),
  ('IE', 'Ireland'),
  ('ID', 'Indonesia'),
  ('MY', 'Malaysia'),
  ('SG', 'Singapore'),
  ('PH', 'Philippines'),
  ('TH', 'Thailand'),
  ('VN', 'Vietnam'),
  ('JP', 'Japan'),
  ('KR', 'South Korea'),
  ('HK', 'Hong Kong'),
  ('IN', 'India'),
  ('PK', 'Pakistan'),
  ('BD', 'Bangladesh'),
  ('AE', 'United Arab Emirates'),
  ('SA', 'Saudi Arabia'),
  ('IL', 'Israel'),
  ('TR', 'Türkiye'),
  ('DE', 'Germany'),
  ('FR', 'France'),
  ('IT', 'Italy'),
  ('ES', 'Spain'),
  ('PT', 'Portugal'),
  ('NL', 'Netherlands'),
  ('BE', 'Belgium'),
  ('CH', 'Switzerland'),
  ('AT', 'Austria'),
  ('SE', 'Sweden'),
  ('NO', 'Norway'),
  ('DK', 'Denmark'),
  ('FI', 'Finland'),
  ('PL', 'Poland'),
  ('CZ', 'Czechia'),
  ('GR', 'Greece'),
  ('RU', 'Russia'),
  ('UA', 'Ukraine'),
  ('BR', 'Brazil'),
  ('MX', 'Mexico'),
  ('AR', 'Argentina'),
  ('CL', 'Chile'),
  ('CO', 'Colombia'),
  ('PE', 'Peru'),
  ('ZA', 'South Africa'),
  ('NG', 'Nigeria'),
  ('KE', 'Kenya'),
  ('EG', 'Egypt'),
];

/// Display name for a market code, falling back to the code itself.
String regionName(String code) {
  for (final entry in ariaRegions) {
    if (entry.$1 == code) return entry.$2;
  }
  return code;
}

/// Languages YouTube Music serves a localised catalogue and UI in.
const ariaLanguages = <(String, String)>[
  ('en', 'English'),
  ('id', 'Bahasa Indonesia'),
  ('ms', 'Bahasa Melayu'),
  ('th', '\u0E20\u0E32\u0E29\u0E32\u0E44\u0E17\u0E22'),
  ('vi', 'Ti\u1EBFng Vi\u1EC7t'),
  ('ja', '\u65E5\u672C\u8A9E'),
  ('ko', '\uD55C\uAD6D\uC5B4'),
  ('hi', '\u0939\u093F\u0928\u094D\u0926\u0940'),
  ('pt', 'Portugu\u00EAs'),
  ('es', 'Espa\u00F1ol'),
  ('fr', 'Fran\u00E7ais'),
  ('de', 'Deutsch'),
  ('it', 'Italiano'),
  ('nl', 'Nederlands'),
  ('pl', 'Polski'),
  ('ru', '\u0420\u0443\u0441\u0441\u043A\u0438\u0439'),
  ('tr', 'T\u00FCrk\u00E7e'),
  ('ar', '\u0627\u0644\u0639\u0631\u0628\u064A\u0629'),
];

/// The language a market normally speaks. Used as the default when the device
/// locale does not name one YouTube Music supports.
String regionLanguage(String code) => switch (code) {
  'ID' => 'id',
  'MY' || 'SG' => 'ms',
  'TH' => 'th',
  'VN' => 'vi',
  'JP' => 'ja',
  'KR' => 'ko',
  'IN' || 'PK' => 'hi',
  'PT' || 'BR' => 'pt',
  'ES' || 'MX' || 'AR' || 'CL' || 'CO' || 'PE' => 'es',
  'FR' || 'BE' => 'fr',
  'DE' || 'AT' || 'CH' => 'de',
  'IT' => 'it',
  'NL' => 'nl',
  'PL' => 'pl',
  'RU' || 'UA' => 'ru',
  'TR' => 'tr',
  'AE' || 'SA' || 'EG' || 'IL' => 'ar',
  _ => 'en',
};

/// Display name for a language code, falling back to the code itself.
String languageName(String code) {
  for (final entry in ariaLanguages) {
    if (entry.$1 == code) return entry.$2;
  }
  return code;
}
