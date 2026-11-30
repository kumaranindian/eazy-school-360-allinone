// SET-01-DEF-05 / DEF-09 / STU-01-DEF-04: the ONE phone, PIN and website
// rule. functions/contact_validation.js mirrors it (school_setup.test.js
// checks the same cases on the server).
import 'package:eazy_school_360/core/validators/validators.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Validators.phone (India, the school country is IN)', () {
    String? p(String v) => Validators.phone(v, countryCode: 'IN');

    test('10 digits, optional +91, spaces and hyphens', () {
      for (final ok in [
        '9876543210',
        '98765 43210',
        '+91 98765 43210',
        '+91-98765-43210',
        '098765 43210', // the trunk prefix (ADM-01-OBS-01)
        '4423456789', // landline with STD code
      ]) {
        expect(p(ok), isNull, reason: ok);
      }
    });

    test('11 digits, letters, a leading 0 or another country code fail', () {
      for (final bad in [
        '98765432101',
        '98765abcde',
        '0442345678',
        '+1 9876543210',
        '12345',
        '++919876543210',
      ]) {
        expect(p(bad), isNotNull, reason: bad);
      }
    });

    test('empty is fine unless required', () {
      expect(p(''), isNull);
      expect(
        Validators.phone('', required: true, countryCode: 'IN'),
        'Phone number is required.',
      );
    });

    test('stored normalised as +91XXXXXXXXXX', () {
      expect(
        Validators.normalizePhone('+91 98765-43210', countryCode: 'IN'),
        '+919876543210',
      );
      expect(
        Validators.normalizePhone('98765 43210', countryCode: 'IN'),
        '+919876543210',
      );
      expect(Validators.normalizePhone('  ', countryCode: 'IN'), isNull);
    });
  });

  test('other countries keep the loose international check', () {
    expect(Validators.phone('+1 (415) 555-0100', countryCode: 'US'), isNull);
    expect(Validators.phone('+44 20 7946 0958'), isNull);
    expect(Validators.phone('call me', countryCode: 'US'), isNotNull);
    expect(
      Validators.normalizePhone(' +1 415 555 0100 ', countryCode: 'US'),
      '+1 415 555 0100',
    );
  });

  group('Validators.postalCode', () {
    test('India: exactly 6 digits, not starting with 0', () {
      expect(Validators.postalCode('600001', countryCode: 'IN'), isNull);
      for (final bad in ['12ab', '012345', '60000', '6000011', 'abc']) {
        expect(
          Validators.postalCode(bad, countryCode: 'IN'),
          'Enter a 6-digit PIN code that does not start with 0.',
          reason: bad,
        );
      }
      expect(Validators.postalCode('', countryCode: 'IN'), isNull);
    });

    test('elsewhere: letters, digits, spaces and hyphens', () {
      expect(Validators.postalCode('SW1A 1AA', countryCode: 'GB'), isNull);
      expect(Validators.postalCode('abc\$', countryCode: 'GB'), isNotNull);
    });
  });

  test('Validators.website: optional, http(s) with a real host', () {
    expect(Validators.website(''), isNull);
    expect(Validators.website('https://school.example.in/about'), isNull);
    expect(Validators.website('http://www.school.org'), isNull);
    for (final bad in [
      'school',
      'www.school.org',
      'ftp://school.org',
      'https://bad host.com',
      'https://localhost',
    ]) {
      expect(Validators.website(bad), isNotNull, reason: bad);
    }
  });
}
