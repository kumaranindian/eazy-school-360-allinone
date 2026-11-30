import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/functions_region.dart';
import '../../../core/errors/setup_callable.dart';

/// "Change sign-in email" (STU-02-DEF-02) through the `changeSignInEmail`
/// callable: the server checks the new address is unique and updates the Auth
/// user, the profile and the record together (with an audit entry). Errors
/// come back as a `ValidationFailure` whose keys name the field (`newEmail`).
class SignInEmailChanger {
  final FirebaseFunctions? _functions;
  SignInEmailChanger([this._functions]);

  /// The new sign-in email, as stored.
  Future<String> change({
    required String schoolId,
    required String branchId,
    required String kind, // PARENT | STAFF
    required String id,
    required String newEmail,
  }) async {
    final out =
        await callSetup(_functions ?? appFunctions(), 'changeSignInEmail', {
          'schoolId': schoolId,
          'branchId': branchId,
          'kind': kind,
          'id': id,
          'newEmail': newEmail,
        });
    return out['email'] as String? ?? newEmail.trim().toLowerCase();
  }
}

final signInEmailChangerProvider = Provider<SignInEmailChanger>(
  (ref) => SignInEmailChanger(),
);
