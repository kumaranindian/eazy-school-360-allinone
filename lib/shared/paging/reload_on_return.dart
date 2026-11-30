import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// For list pages that fetch once (STU-01-DEF-02, HW-01-DEF-01,
/// COM-01-DEF-01). Their create, edit and detail pages are child routes
/// (`/students/new`, `/homework/:id`, ...), and the shell keeps the list
/// mounted underneath, so without this the list shows the data of its first
/// load. [onReturn] runs each time the page's own route is current again
/// after another route was on top, so a create, edit or delete made there
/// shows at once.
///
/// It listens to the router DELEGATE, which notifies on a pop (the back
/// arrow, `context.pop()`, Android back) as well as on go/push. The route
/// information provider it used before is silent on a pop, so coming back
/// from "Admit student" -> profile -> back left the list at its first load
/// (STU-01-DEF-02, STF-01-DEF-04).
mixin ReloadOnReturn<T extends StatefulWidget> on State<T> {
  GoRouter? _router;
  String? _ownPath;
  bool _away = false;

  /// Reload the list (and anything counted from it).
  void onReturn();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (router == _router) return;
    _router?.routerDelegate.removeListener(_routeChanged);
    _router = router;
    if (router == null) return;
    try {
      _ownPath ??= GoRouterState.of(context).matchedLocation;
    } catch (_) {
      return; // not inside a GoRoute page (e.g. a test harness)
    }
    router.routerDelegate.addListener(_routeChanged);
  }

  void _routeChanged() {
    final router = _router;
    if (router == null || !mounted) return;
    // The top route (a pushed page keeps the base uri, so use its match).
    final config = router.routerDelegate.currentConfiguration;
    if (config.isEmpty) return;
    final path = config.last.matchedLocation;
    if (path != _ownPath) {
      _away = true;
    } else if (_away) {
      _away = false;
      // A pop can notify while a frame is being built; reload after it.
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) onReturn();
        });
      } else {
        onReturn();
      }
    }
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_routeChanged);
    super.dispose();
  }
}
