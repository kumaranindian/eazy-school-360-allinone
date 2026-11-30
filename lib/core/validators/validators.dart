import '../constants/app_constants.dart';

/// Small, composable form-field validators returning a user-facing error
/// string, or `null` when the value is valid — the shape `TextFormField`
/// and friends expect for `validator:`.
abstract final class Validators {
  // Local part: the RFC 5322 "atext" characters and single dots (no
  // leading, trailing or doubled dot). Domain: dot-separated labels of
  // letters, digits and inner hyphens, ending in a 2+ letter top-level
  // domain. Rejects markup such as `<script>` before it reaches a record.
  static final RegExp _emailPattern = RegExp(
    r"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+(\.[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+)*"
    r'@([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$',
  );

  /// RFC 5321 limits.
  static const int _maxEmailLocalPart = 64;
  static const int _maxEmailLength = 254;

  static String? required(String? value, {String fieldName = 'This field'}) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required.';
    }
    return null;
  }

  static String? email(String? value) {
    final requiredError = required(value, fieldName: 'Email');
    if (requiredError != null) return requiredError;
    final email = value!.trim();
    final at = email.lastIndexOf('@');
    if (email.length > _maxEmailLength ||
        at > _maxEmailLocalPart ||
        !_emailPattern.hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  static final RegExp _phonePattern = RegExp(r'^\+?[0-9\-\s()]{7,20}$');
  static final RegExp _indianPhoneChars = RegExp(r'^\+?[0-9\s\-()]+$');
  static final RegExp _indianTenDigits = RegExp(r'^[1-9][0-9]{9}$');

  /// The ONE phone rule for every phone field (SET-01-DEF-05/-09), mirrored
  /// by `functions/contact_validation.js` (`normalizePhone`).
  ///
  /// For a school in India ([countryCode] `IN`, Regional settings): an
  /// Indian mobile or landline with its STD code, 10 digits not starting
  /// with 0, optionally after `+91`; spaces, hyphens and brackets are
  /// ignored. Elsewhere it is loose on purpose (this app doesn't know every
  /// country's format): digits with optional spaces, hyphens, brackets and
  /// one leading `+`, 7 to 15 digits in all (the E.164 maximum).
  static String? phone(
    String? value, {
    bool required = false,
    String? countryCode,
  }) {
    if (value == null || value.trim().isEmpty) {
      return required ? 'Phone number is required.' : null;
    }
    final trimmed = value.trim();
    if (countryCode == 'IN') {
      return indianPhone(trimmed) == null
          ? 'Enter a 10-digit phone number (optionally starting with +91).'
          : null;
    }
    final digits = trimmed.replaceAll(RegExp(r'\D'), '').length;
    if (!_phonePattern.hasMatch(trimmed) || digits < 7 || digits > 15) {
      return 'Enter a valid phone number.';
    }
    return null;
  }

  /// An Indian number as stored (`+91XXXXXXXXXX`), or null when [value] is
  /// not a valid Indian phone number.
  static String? indianPhone(String value) {
    final v = value.trim();
    if (!_indianPhoneChars.hasMatch(v)) return null;
    var digits = v.replaceAll(RegExp(r'\D'), '');
    if (v.startsWith('+')) {
      if (!digits.startsWith('91')) return null;
      digits = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1); // the trunk prefix: 098765 43210
    }
    return _indianTenDigits.hasMatch(digits) ? '+91$digits' : null;
  }

  /// A valid phone [value] the way it is stored: India normalised to
  /// `+91XXXXXXXXXX`, other countries trimmed; null for an empty value.
  /// Call after [phone] has accepted it.
  static String? normalizePhone(String? value, {String? countryCode}) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return null;
    if (countryCode == 'IN') return indianPhone(v) ?? v;
    return v;
  }

  /// A PIN / postal code (SET-01-DEF-05, STU-01-DEF-04). India: exactly 6
  /// digits, not starting with 0. Elsewhere: 3 to 10 letters, digits,
  /// spaces or hyphens. Mirrors `isPostalCode` in contact_validation.js.
  static String? postalCode(
    String? value, {
    bool required = false,
    String? countryCode,
  }) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return required ? 'Postal code is required.' : null;
    if (countryCode == 'IN') {
      return RegExp(r'^[1-9][0-9]{5}$').hasMatch(v)
          ? null
          : 'Enter a 6-digit PIN code that does not start with 0.';
    }
    return RegExp(r'^[A-Za-z0-9][A-Za-z0-9 -]{1,8}[A-Za-z0-9]$').hasMatch(v)
        ? null
        : 'Enter a valid postal code.';
  }

  /// An optional website: when given, an http(s) URL with a real host name.
  /// Mirrors `isWebsite` in contact_validation.js.
  static String? website(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return null;
    const message = 'Enter a website starting with http:// or https://.';
    if (v.length > 2048 || RegExp(r'\s').hasMatch(v)) return message;
    final uri = Uri.tryParse(v);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        !RegExp(
          r'^([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$',
        ).hasMatch(uri.host)) {
      return message;
    }
    return null;
  }

  /// A whole number from [min] to [max]; empty is allowed unless [required]
  /// (SET-01-DEF-01: a section capacity of 0 or -5 was accepted).
  static String? wholeNumber(
    String? value, {
    int min = 1,
    int max = 10000,
    bool required = false,
    String fieldName = 'This field',
  }) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return required ? '$fieldName is required.' : null;
    final n = int.tryParse(v);
    if (n == null || !RegExp(r'^-?\d+$').hasMatch(v)) {
      return 'Enter a whole number.';
    }
    if (n < min) return 'Enter $min or more.';
    if (n > max) return 'Enter $max or less.';
    return null;
  }

  static String? password(String? value) {
    final requiredError = required(value, fieldName: 'Password');
    if (requiredError != null) return requiredError;
    if (value!.length < AppConstants.minPasswordLength) {
      return 'Password must be at least ${AppConstants.minPasswordLength} characters.';
    }
    return null;
  }

  /// A password being chosen (sign-up, first-sign-in change, admin-defined):
  /// at least [AppConstants.minPasswordLength] characters with a letter and
  /// a number. Signing in uses [password], so existing passwords still work.
  static String? newPassword(String? value) {
    final requiredError = required(value, fieldName: 'Password');
    if (requiredError != null) return requiredError;
    return newPasswordProblem(value!);
  }

  /// The [newPassword] rule without the "required" check.
  static String? newPasswordProblem(String value) {
    if (value.length < AppConstants.minPasswordLength) {
      return 'Use at least ${AppConstants.minPasswordLength} characters.';
    }
    if (!RegExp('[A-Za-z]').hasMatch(value) || !RegExp(r'\d').hasMatch(value)) {
      return 'Include at least one letter and one number.';
    }
    return null;
  }

  /// For a logo/photo upload — checks extension and size without touching
  /// `dart:io` (keeps this usable on Web, where there is no `File`).
  /// Returns a user-facing message, or `null` if the file is acceptable.
  static String? imageFile({
    required String fileName,
    required int sizeBytes,
    int maxSizeBytes = 2 * 1024 * 1024,
    Set<String> allowedExtensions = const {'jpg', 'jpeg', 'png', 'webp'},
  }) {
    final extension = fileName.split('.').last.toLowerCase();
    if (!allowedExtensions.contains(extension)) {
      return 'Please choose a ${allowedExtensions.join(', ')} image.';
    }
    if (sizeBytes > maxSizeBytes) {
      final maxMb = (maxSizeBytes / (1024 * 1024)).toStringAsFixed(0);
      return 'Image must be smaller than ${maxMb}MB.';
    }
    return null;
  }

  /// Combine multiple validators, returning the first failure.
  static String? Function(String?) combine(
    List<String? Function(String?)> validators,
  ) {
    return (value) {
      for (final validator in validators) {
        final error = validator(value);
        if (error != null) return error;
      }
      return null;
    };
  }
}
