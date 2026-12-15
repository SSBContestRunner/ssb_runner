import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/state/app/app_process_bootstrap.dart';

void main() {
  test(
    'the default bootstrap warms and stops the shared compute pool',
    () async {
      const bootstrap = AppProcessBootstrap();
      addTearDown(bootstrap.disposeComputePool);

      await bootstrap.initComputePool();

      expect(computePool.isInitialized, isTrue);
      expect(computePool.workerCount, greaterThan(0));

      await bootstrap.disposeComputePool();

      expect(computePool.isInitialized, isFalse);
      expect(computePool.workerCount, 0);
    },
  );
}
