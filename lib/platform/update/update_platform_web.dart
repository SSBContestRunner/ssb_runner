import 'package:ssb_runner/update/update_platform_services.dart';

/// Browsers keep their existing update banner and never call the desktop
/// updater, so no services are created on the web.
Future<UpdatePlatformServices?> createUpdatePlatformServices() async => null;
