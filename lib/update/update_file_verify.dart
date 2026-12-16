import 'package:crypto/crypto.dart' as crypto;
import 'package:ssb_runner/update/update_download_models.dart';
import 'package:ssb_runner/update/update_file_store.dart';

/// Relative cache path of the final verified asset.
String updateCachePath(DownloadTarget target) =>
    'update/cache/${target.manifestSha256}/${target.asset.name}';

/// Verifies the stored file length and SHA-256 against the signed manifest.
Future<bool> verifyStoredAsset({
  required UpdateFileStore files,
  required String relativePath,
  required int size,
  required String sha256,
}) async {
  try {
    if (await files.length(relativePath) != size) {
      return false;
    }
    final stream = await files.openRead(relativePath);
    final digest = await crypto.sha256.bind(stream).first;
    return digest.toString() == sha256;
  } on Object {
    return false;
  }
}
