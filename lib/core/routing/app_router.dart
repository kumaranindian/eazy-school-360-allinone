import '../logging/app_logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/account_deletion/presentation/pages/account_deletion_page.dart';
import '../../features/authentication/presentation/pages/account_inactive_page.dart';
import '../../features/authentication/presentation/pages/change_initial_password_page.dart';
import '../../features/authentication/presentation/providers/initial_password_providers.dart';
import '../../features/admission/presentation/pages/public_enquiry_page.dart';
import '../../features/authentication/presentation/pages/forgot_password_page.dart';
import '../../features/authentication/presentation/pages/login_page.dart';
import '../../features/authentication/presentation/pages/register_page.dart';
import '../../features/authentication/presentation/pages/splash_page.dart';
import '../../features/authentication/presentation/providers/auth_providers.dart';
import '../../features/academic_setup/presentation/academic_setup_routes.dart';
import '../../features/dashboard/presentation/pages/dashboard_page.dart';
import '../../features/fees/presentation/fees_routes.dart';
import '../../features/help/presentation/help_routes.dart';
import '../../features/expenses/presentation/expenses_routes.dart';
import '../../features/payroll/presentation/my_payslips_routes.dart';
import '../../features/payroll/presentation/payroll_routes.dart';
import '../../features/leave/presentation/leave_routes.dart';
import '../../features/timetable/presentation/timetable_routes.dart';
import '../../features/homework/presentation/homework_routes.dart';
import '../../features/announcements/presentation/announcement_routes.dart';
import '../../features/exams/presentation/exam_routes.dart';
import '../../features/notifications/presentation/notification_routes.dart';
import '../../features/communication/presentation/message_routes.dart';
import '../../features/school_setup/presentation/pages/create_school_page.dart';
import '../../features/school_setup/presentation/pages/school_setup_page.dart';
import '../../features/attendance/presentation/attendance_routes.dart';
import '../../features/staff/presentation/staff_routes.dart';
import '../../features/admission/presentation/admission_routes.dart';
import '../../features/students/presentation/parents_routes.dart';
import '../../features/students/presentation/students_routes.dart';
import '../../features/users/presentation/pages/users_page.dart';
import '../../features/branding/presentation/pages/platform_branding_page.dart';
import '../../features/platform_admin/presentation/pages/platform_admins_page.dart';
import '../../features/platform_admin/presentation/pages/platform_audit_page.dart';
import '../../features/platform_admin/presentation/pages/platform_audit_trail_page.dart';
import '../../features/platform_admin/presentation/pages/platform_availability_page.dart';
import '../../features/platform_admin/presentation/pages/platform_billing_page.dart';
import '../../features/platform_admin/presentation/pages/platform_notices_page.dart';
import '../../features/platform_admin/presentation/pages/platform_deletions_page.dart';
import '../../features/platform_admin/presentation/pages/platform_school_detail_page.dart';
import '../../features/platform_admin/presentation/pages/platform_schools_page.dart';
import '../../features/platform_admin/presentation/pages/platform_home_page.dart';
import '../../features/platform_admin/presentation/pages/platform_mfa_page.dart';
import '../../features/platform_admin/presentation/providers/platform_session_providers.dart';
import '../../features/platform_admin/presentation/widgets/platform_scaffold.dart';
import '../permissions/user_role.dart';
import '../tenant/account_inactive_exception.dart';
import '../tenant/tenant_context.dart';
import '../tenant/tenant_context_provider.dart';
import 'app_routes.dart';
import 'return_to.dart';
import 'app_shell.dart';

/// Notifies GoRouter to re-run its redirect whenever auth state or tenant
/// context changes — e.g. a sign-out while already on `/dashboard`
/// immediately redirects to `/login`, and a newly-created school
/// immediately redirects away from `/create-school`.
class _RouterRefreshListenable extends ChangeNotifier {
  _RouterRefreshListenable(Ref ref) {
    ref.listen(authStateChangesProvider, (_, __) => notifyListeners());
    ref.listen(tenantContextProvider, (_, __) => notifyListeners());
    ref.listen(sessionSecurityProvider, (_, __) => notifyListeners());
  }
}

/// Route guard chain (see `test/widget/app_router_test.dart` for the cases
/// this is expected to resolve):
///
/// 1. Auth state unresolved → stay on `/` (splash).
/// 2. Signed out → confined to `/login` and `/forgot-password`.
/// 3. Signed in, tenant context still loading → stay on `/` (splash).
/// 4. Signed in, account not ACTIVE (invited/disabled) → confined to
///    `/account-inactive`.
/// 5. Signed in, no profile yet → confined to `/create-school`.
/// 6. Signed in, tenant resolved → kept off the auth/onboarding-only
///    pages, and off any route whose [AppRoutes.requiredPermissions] entry
///    the caller's role lacks.
///
/// This is a UX redirect only — it is not a substitute for Firestore
/// security rules, which remain the real authorization boundary (see
/// SECURITY_ARCHITECTURE.md).
final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _RouterRefreshListenable(ref);
  // Pages opened with context.push (Add staff, Admit student, New homework…)
  // show their own address, so a browser refresh or Back returns to that
  // page instead of the list it was opened from (STF-01-OBS-02).
  GoRouter.optionURLReflectsImperativeAPIs = true;

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final authState = ref.read(authStateChangesProvider);
      // fullPath is the route's configured TEMPLATE (e.g.
      // "/students/:studentId"), not the resolved location with real
      // values — required so AppRoutes.requiredPermissions can key a
      // dynamic route by its template. For every static route (no path
      // params) fullPath and matchedLocation are identical, so this is a
      // safe, non-breaking lookup key change for routes that predate
      // Milestone 3 too.
      final path = state.fullPath ?? state.matchedLocation;

      // The public enquiry form is open to everyone, signed in or not; it
      // never shows or needs tenant data.
      if (path == AppRoutes.publicAdmission) return null;

      if (!authState.hasValue && !authState.hasError) {
        return path == '/' ? null : ReturnTo.redirect('/', state.uri);
      }

      final isLoggedIn = authState.value != null;
      if (!isLoggedIn) {
        if (path == AppRoutes.login ||
            path == AppRoutes.register ||
            path == AppRoutes.forgotPassword) {
          return null;
        }
        return ReturnTo.redirect(AppRoutes.login, state.uri);
      }

      final tenantState = ref.read(tenantContextProvider);

      if (tenantState.hasError) {
        if (tenantState.error is AccountInactiveException) {
          return path == AppRoutes.accountInactive
              ? null
              : AppRoutes.accountInactive;
        }
        // Any other tenant-loading error: let '/' show it with a retry,
        // rather than the router trying to encode every failure path.
        return path == '/' ? null : ReturnTo.redirect('/', state.uri);
      }

      if (!tenantState.hasValue) {
        return path == '/' ? null : ReturnTo.redirect('/', state.uri);
      }

      final tenant = tenantState.value;
      // Account switch: for a moment the tenant context can still hold the
      // *previous* user's profile while it reloads. Never show or authorise
      // anything from it — wait on the splash until it belongs to this uid.
      if (tenant != null && tenant.user.userId != authState.value!.uid) {
        return path == '/' ? null : ReturnTo.redirect('/', state.uri);
      }
      if (tenant == null) {
        return path == AppRoutes.createSchool
            ? null
            : ReturnTo.redirect(AppRoutes.createSchool, state.uri);
      }

      // Platform administrators (Avail404): the second factor comes first (the
      // rules and server refuse them without it), then they stay on the
      // platform pages unless their profile carries a school.
      if (tenant.role == UserRole.platformAdmin) {
        final security = ref.read(sessionSecurityProvider);
        if (security.isLoading) {
          return path == '/' ? null : ReturnTo.redirect('/', state.uri);
        }
        final secured = security.value?.secondFactorSignedIn ?? false;
        // A reload or deep link keeps where it was going (`?from=`) through
        // the splash and the two-step page, and returns there once the
        // session is secured (QA PLAT-01 DEF-06).
        final platformFrom = _platformDestination(state.uri);
        if (!secured) {
          return path == AppRoutes.platformMfa
              ? null
              : ReturnTo.redirect(AppRoutes.platformMfa, state.uri);
        }
        if (path == AppRoutes.platformMfa) {
          return platformFrom ?? AppRoutes.platformHome;
        }
        final onPlatformPage =
            path == AppRoutes.platformHome ||
            path.startsWith('${AppRoutes.platformHome}/');
        if (tenant.school == null && !onPlatformPage) {
          return platformFrom ?? AppRoutes.platformHome;
        }
      } else if (path == AppRoutes.platformMfa ||
          path == AppRoutes.platformHome ||
          path.startsWith('${AppRoutes.platformHome}/')) {
        return AppRoutes.dashboard;
      }

      // First sign-in with an admin-set / derived password: replace it first.
      // Checked BEFORE the "signed in -> dashboard" step below, so straight
      // after signing in nothing else opens and no data is queried
      // (PAR-01-DEF-01 / STF-01-DEF-06; the rules deny the data meanwhile).
      if (tenant.user.login?.mustChangePassword == true &&
          !ref.read(initialPasswordGateDismissedProvider)) {
        AppLogger.trace(
          'redirect to change-password (mustChangePassword) from $path',
          tag: 'Router',
        );
        return path == AppRoutes.changePassword
            ? null
            : AppRoutes.changePassword;
      }

      const signedOutOrOnboardingPaths = {
        '/',
        AppRoutes.login,
        AppRoutes.register,
        AppRoutes.forgotPassword,
        AppRoutes.createSchool,
        AppRoutes.accountInactive,
      };
      if (signedOutOrOnboardingPaths.contains(path)) {
        // Back to the page the user was headed for (permissions are checked
        // when that location is redirected in turn).
        // go_router does not run this redirect again on the location it
        // returns, so the target is checked here for THIS user: a page left
        // by the previous account (a platform page, or one this role may not
        // open) falls back to the dashboard (DASH-01-DEF-01).
        final from = ReturnTo.safe(state.uri.queryParameters[ReturnTo.param]);
        return from != null && _mayOpen(tenant, from)
            ? from
            : AppRoutes.dashboard;
      }

      if (path == AppRoutes.changePassword) return AppRoutes.dashboard;

      final requiredPermission = AppRoutes.requiredPermissions[path];
      if (requiredPermission != null && !tenant.can(requiredPermission)) {
        AppLogger.trace(
          'redirect to dashboard: role ${tenant.role.wireValue} lacks '
          '$requiredPermission for $path',
          tag: 'Router',
        );
        return AppRoutes.dashboard;
      }
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SplashPage()),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: AppRoutes.register,
        builder: (context, state) => const RegisterPage(),
      ),
      GoRoute(
        path: AppRoutes.forgotPassword,
        builder: (context, state) => const ForgotPasswordPage(),
      ),
      GoRoute(
        path: AppRoutes.publicAdmission,
        builder: (context, state) =>
            PublicEnquiryPage(slug: state.pathParameters['slug'] ?? ''),
      ),
      GoRoute(
        path: AppRoutes.changePassword,
        builder: (context, state) => const ChangeInitialPasswordPage(),
      ),
      GoRoute(
        path: AppRoutes.accountInactive,
        builder: (context, state) => const AccountInactivePage(),
      ),
      GoRoute(
        path: AppRoutes.deleteAccount,
        builder: (context, state) => const AccountDeletionPage(),
      ),
      GoRoute(
        path: AppRoutes.platformHome,
        builder: (context, state) => const PlatformHomePage(),
        routes: [
          GoRoute(
            path: 'admins',
            builder: (context, state) => const PlatformAdminsPage(),
          ),
          GoRoute(
            path: 'branding',
            builder: (context, state) => const PlatformScaffold(
              title: 'Platform branding',
              child: PlatformBrandingPage(
                parentRoute: AppRoutes.platformHome,
                parentLabel: 'Platform',
              ),
            ),
          ),
          GoRoute(
            path: 'schools',
            builder: (context, state) => const PlatformSchoolsPage(),
            routes: [
              GoRoute(
                path: ':schoolId',
                builder: (context, state) => PlatformSchoolDetailPage(
                  schoolId: state.pathParameters['schoolId']!,
                ),
              ),
            ],
          ),
          GoRoute(
            path: 'deletions',
            builder: (context, state) => const PlatformDeletionsPage(),
          ),
          GoRoute(
            path: 'audit',
            builder: (context, state) => const PlatformAuditPage(),
          ),
          GoRoute(
            path: 'audit-trail',
            builder: (context, state) => const PlatformAuditTrailPage(),
          ),
          GoRoute(
            path: 'billing',
            builder: (context, state) => const PlatformBillingPage(),
          ),
          GoRoute(
            path: 'notices',
            builder: (context, state) => const PlatformNoticesPage(),
          ),
          GoRoute(
            path: 'availability',
            builder: (context, state) => const PlatformAvailabilityPage(),
          ),
          GoRoute(
            path: 'mfa',
            builder: (context, state) => const PlatformMfaPage(),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.createSchool,
        builder: (context, state) => const CreateSchoolPage(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.dashboard,
                builder: (context, state) => const DashboardPage(),
                routes: [
                  GoRoute(
                    path: 'more',
                    builder: (context, state) => const MoreToolsPage(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.school,
                builder: (context, state) => const SchoolSetupPage(),
              ),
            ],
          ),
          StatefulShellBranch(routes: academicSetupRoutes()),
          StatefulShellBranch(routes: studentsRoutes()),
          StatefulShellBranch(routes: parentsRoutes()),
          StatefulShellBranch(routes: admissionRoutes()),
          StatefulShellBranch(routes: staffRoutes()),
          StatefulShellBranch(routes: attendanceRoutes()),
          StatefulShellBranch(routes: feesRoutes()),
          StatefulShellBranch(routes: myFeesRoutes()),
          StatefulShellBranch(routes: leaveRoutes()),
          StatefulShellBranch(routes: myLeaveRoutes()),
          StatefulShellBranch(routes: expenseRoutes()),
          StatefulShellBranch(routes: payrollRoutes()),
          StatefulShellBranch(routes: myPayslipsRoutes()),
          StatefulShellBranch(routes: timetableRoutes()),
          StatefulShellBranch(routes: myTimetableRoutes()),
          StatefulShellBranch(routes: homeworkRoutes()),
          StatefulShellBranch(routes: myHomeworkRoutes()),
          StatefulShellBranch(routes: announcementRoutes()),
          StatefulShellBranch(routes: examRoutes()),
          StatefulShellBranch(routes: myAttendanceRoutes()),
          StatefulShellBranch(routes: myResultsRoutes()),
          StatefulShellBranch(routes: notificationRoutes()),
          StatefulShellBranch(routes: messageRoutes()),
          StatefulShellBranch(routes: myStaffProfileRoutes()),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.users,
                builder: (context, state) => const UsersPage(),
              ),
            ],
          ),
          StatefulShellBranch(routes: helpRoutes()),
        ],
      ),
    ],
  );
});

/// Whether [tenant] may open [target] (a `?from=` destination): platform
/// pages only for platform administrators, and the route's permission when
/// it has one (DASH-01-DEF-01).
bool _mayOpen(TenantContext tenant, String target) {
  final path = Uri.parse(target).path;
  final platform =
      path == AppRoutes.platformHome ||
      path.startsWith('${AppRoutes.platformHome}/') ||
      path == AppRoutes.platformMfa;
  if (platform) return tenant.role == UserRole.platformAdmin;
  for (final entry in AppRoutes.requiredPermissions.entries) {
    if (_templateMatches(entry.key, path)) return tenant.can(entry.value);
  }
  return true;
}

/// `/students/:studentId` matches `/students/abc`.
bool _templateMatches(String template, String path) {
  final a = template.split('/');
  final b = path.split('/');
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!a[i].startsWith(':') && a[i] != b[i]) return false;
  }
  return true;
}

/// The `?from=` destination carried by [uri] when it is a platform page,
/// else null (a platform admin without a school only goes to those).
String? _platformDestination(Uri uri) {
  final from = ReturnTo.safe(uri.queryParameters[ReturnTo.param]);
  if (from == null) return null;
  final path = Uri.parse(from).path;
  if (path == AppRoutes.platformMfa) return null;
  final isPlatform =
      path == AppRoutes.platformHome ||
      path.startsWith('${AppRoutes.platformHome}/');
  return isPlatform ? from : null;
}
