import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart' show AsyncAction;
import 'package:ssb_runner/platform/restart/restart_app.dart' as restart;
import 'package:ssb_runner/platform/share/web_challenge_query.dart'
    as challenge;

/// Process-level services: restart, compute workers and the web challenge
/// query consumed on the first run.
@immutable
class AppProcessBootstrap {
  const new({
    this.restartApplication = restart.restartApplication,
    this.initComputePool = _initComputePool,
    this.disposeComputePool = _disposeComputePool,
    this.takeWebChallengeQuery = challenge.takeWebChallengeQuery,
  });

  final AsyncAction restartApplication;
  final AsyncAction initComputePool;
  final AsyncAction disposeComputePool;
  final challenge.WebChallengeQuery Function() takeWebChallengeQuery;
}

/// Starts the shared compute pool.
///
/// A default value must be a constant expression, and `computePool.init(...)`
/// with a bound worker count is a call, so it cannot be a tear-off.
Future<void> _initComputePool() => computePool.init(maxWorkers: 4);

/// Stops the shared compute pool; a method tear-off is not a constant either.
Future<void> _disposeComputePool() => computePool.dispose();
