import 'package:ssb_runner/update/update_file_store.dart';
import 'package:ssb_runner/update/update_runtime_state.dart';

/// Reads and atomically rewrites `update/state.json` in the private store.
class UpdateStateStore {
  const new(this.files);

  final UpdateFileStore files;

  static const String statePath = 'update/state.json';

  Future<UpdateRuntimeState> load() async {
    try {
      return UpdateRuntimeState.decode(await files.readText(statePath));
    } on Object {
      return const UpdateRuntimeState();
    }
  }

  Future<void> save(UpdateRuntimeState state) =>
      files.writeTextAtomic(statePath, state.encode());
}
