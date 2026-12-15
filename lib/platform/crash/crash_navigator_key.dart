import 'package:flutter/widgets.dart';

/// Navigator key shared by `Catcher2` and `MaterialApp`.
///
/// It lives outside `lib/ui/` so the UI layer does not have to import
/// `catcher_2` just to reach the key the error handler pushes routes on.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
