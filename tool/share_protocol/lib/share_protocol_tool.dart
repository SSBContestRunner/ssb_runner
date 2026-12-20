/// Pure-Dart helpers for the share protocol generator.
///
/// The generator must not import the Flutter app package: `dart run` executes
/// the build hooks of every dependency in the invoked package graph, and the
/// app graph contains native packages that cannot build on the plain Linux
/// static-analysis runner (docs/design/ci_linux_deps_zero_apt_design.md).
library;

export 'src/extract_prefix.dart';
export 'src/normalize_callsign.dart';
export 'src/prefix_table.dart';
