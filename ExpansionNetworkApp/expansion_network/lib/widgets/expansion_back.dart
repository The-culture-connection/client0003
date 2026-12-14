import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../auth/auth_controller.dart';

/// Back out of a screen that may have been opened with nothing under it — a
/// push notification, a `go()` from a tab, a deep link.
///
/// Pops when there is a page to pop; otherwise returns to the Expansion app
/// (Networking Hall) for members, instead of detouring through the
/// Mortarverse chooser. Accounts without Expansion access fall back to their
/// entry route ([AuthController.expansionEntryRoute]).
void backToExpansion(BuildContext context) {
  if (context.canPop()) {
    context.pop();
    return;
  }
  context.go(context.read<AuthController>().expansionEntryRoute);
}

/// Where "Back" lands when nothing can be popped (see [backToExpansion]).
String expansionHome(BuildContext context) => context.read<AuthController>().expansionEntryRoute;
