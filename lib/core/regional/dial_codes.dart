/// International dialling codes for the countries a school can pick. Keep in
/// step with `functions/dial_codes.js`.
const dialCodes = <String, String>{
  'IN': '91', 'US': '1', 'GB': '44', 'IE': '353', 'AE': '971', 'SA': '966', //
  'QA': '974', 'KW': '965', 'BH': '973', 'OM': '968', 'JO': '962', 'EG': '20',
  'SG': '65', 'MY': '60', 'ID': '62', 'PH': '63', 'TH': '66', 'VN': '84',
  'BD': '880', 'LK': '94', 'NP': '977', 'PK': '92', 'JP': '81', 'KR': '82',
  'CN': '86', 'AU': '61', 'NZ': '64', 'CA': '1', 'MX': '52', 'BR': '55',
  'ZA': '27', 'NG': '234', 'KE': '254', 'GH': '233', 'UG': '256', 'TZ': '255',
  'RW': '250', 'SN': '221', 'DE': '49', 'FR': '33', 'ES': '34', 'IT': '39',
  'NL': '31', 'CH': '41',
};

/// A phone in E.164 (`+<country code><number>`): what is stored where a phone
/// must be unique (staff, STF-01-DEF-02). A number typed with `+` keeps its
/// own code; otherwise the school's is added (a leading trunk 0 dropped).
String toE164(String phone, {required String countryCode}) {
  final trimmed = phone.trim();
  var digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
  if (trimmed.startsWith('+')) return '+$digits';
  final code = dialCodes[countryCode.toUpperCase()] ?? '91';
  if (digits.startsWith('0')) digits = digits.substring(1);
  if (digits.length > 10 && digits.startsWith(code)) return '+$digits';
  return '+$code$digits';
}
