import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart' show AsyncAction;
import 'package:ssb_runner/platform/restart/restart_app.dart';
import 'package:ssb_runner/platform/share/web_challenge_query.dart';

/// Process-level services: restart, compute workers and the web challenge
/// query consumed on the first run.
@immutable
class AppProcessBootstrap {
  const new({
    this.restartApplication = _restartApplication,
    this.initComputePool = _initComputePool,
    this.disposeComputePool = _disposeComputePool,
    this.takeWebChallengeQuery = _takeWebChallengeQuery,
  });

  final AsyncAction restartApplication;
  final AsyncAction initComputePool;
  final AsyncAction disposeComputePool;
  final WebChallengeQuery Function() takeWebChallengeQuery;
}

/// Default restart; the field name shadows the platform function.
Future<void> _restartApplication() => restartApplication();

Future<void> _initComputePool() => computePool.init(maxWorkers: 4);

/// Default worker disposal; a method tear-off is not a constant expression.
Future<void> _disposeComputePool() => computePool.dispose();

/// Default challenge query; the field name shadows the platform function.
WebChallengeQuery _takeWebChallengeQuery() => takeWebChallengeQuery();
