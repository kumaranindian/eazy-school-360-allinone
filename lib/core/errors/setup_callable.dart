import 'package:cloud_functions/cloud_functions.dart';

import 'app_failure.dart';
import 'error_mapper.dart';

/// Calls one of the School Setup / Students callables (`functions/school_setup.js`)
/// and maps its errors: the server's user-facing message (`details.cause`)
/// and the fields it names (`details.keys`) become a [ValidationFailure], so
/// a form can show the message under the field the server refused.
Future<Map<String, dynamic>> callSetup(
  FirebaseFunctions functions,
  String name,
  Map<String, dynamic> data,
) async {
  try {
    final r = await functions.httpsCallable(name).call(data);
    return (r.data as Map?)?.cast<String, dynamic>() ?? const {};
  } on FirebaseFunctionsException catch (e, st) {
    final details = e.details is Map ? e.details as Map : const {};
    final cause = details['cause']?.toString();
    final keys = [
      for (final k in (details['keys'] as List?) ?? const []) k.toString(),
    ];
    switch (e.code) {
      case 'invalid-argument':
      case 'failed-precondition':
        if (cause != null && cause.isNotEmpty) {
          throw ValidationFailure(cause, keys: keys);
        }
        throw ValidationFailure(
          'Some details were not accepted. Check and try again.',
          keys: keys,
        );
      case 'permission-denied':
        throw const PermissionFailure(
          'You do not have permission to make this change.',
        );
      case 'not-found':
        throw const NotFoundFailure('That item could not be found.');
      default:
        throw mapExceptionToFailure(e, st);
    }
  }
}
