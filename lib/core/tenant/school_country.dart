import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tenant_context_provider.dart';

/// The signed-in school's country (Regional settings), for the one phone and
/// PIN rule (`Validators.phone` / `Validators.postalCode`, strict for IN).
/// Older schools without regional settings are Indian, as on the server.
String schoolCountryCode(WidgetRef ref) =>
    ref.read(tenantContextProvider).value?.school?.regional.countryCode ?? 'IN';
