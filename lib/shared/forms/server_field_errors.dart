import '../../core/errors/app_failure.dart';

/// Shows a message the SERVER refused under the field it names
/// (`ValidationFailure.keys`), next to the field's own validator: the same
/// rule is checked in the form and by the callable, and if the two ever
/// disagree the user still sees the server's reason in the right place.
///
/// Wrap each validator with [wrap], call [clear] from the field's
/// `onChanged`, and after a failed save call [apply] and re-validate the form
/// (AppForm then scrolls to the first field in error).
class ServerFieldErrors {
  final Map<String, String> _errors = {};

  String? Function(String?) wrap(
    String key, [
    String? Function(String?)? validator,
  ]) =>
      (value) => _errors[key] ?? validator?.call(value);

  void clear(String key) => _errors.remove(key);

  /// Records [error]'s message under each field it names in [fields] (the
  /// keys this form has). Returns whether any field took it.
  bool apply(Object? error, Iterable<String> fields) {
    _errors.clear();
    if (error is! ValidationFailure) return false;
    final known = fields.toSet();
    for (final k in error.keys) {
      if (known.contains(k)) _errors[k] = error.message;
    }
    return _errors.isNotEmpty;
  }

  String? operator [](String key) => _errors[key];
}
