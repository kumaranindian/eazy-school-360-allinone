import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/functions_region.dart';
import '../../../../core/errors/setup_callable.dart';

/// True once the person has been let past the "change your initial password"
/// screen without changing it — only done for sign-ins that do not use a
/// password (Google, phone code), where the password is not in play.
class InitialPasswordGateDismissed extends Notifier<bool> {
  @override
  bool build() => false;

  void dismiss() => state = true;
}

final initialPasswordGateDismissedProvider =
    NotifierProvider<InitialPasswordGateDismissed, bool>(
      InitialPasswordGateDismissed.new,
    );

/// Calls the `changeInitialPassword` function with the temporary and the new
/// password (sent over the callable and nowhere else). The server checks the
/// policy, that the account is flagged, that the new one differs from the
/// temporary one and that the temporary one is right (PAR-01-DEF-02). Its
/// refusals come back as a ValidationFailure naming `currentPassword` or
/// `newPassword`.
final changeInitialPasswordProvider =
    Provider<
      Future<void> Function({
        required String currentPassword,
        required String newPassword,
      })
    >((ref) {
      return ({required currentPassword, required newPassword}) async {
        await callSetup(appFunctions(), 'changeInitialPassword', {
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        });
      };
    });
