import 'package:ssb_runner/update/update_asset.dart';

const UpdateAssetKey windowsInstallerKey = UpdateAssetKey(
  platform: UpdatePlatform.windows,
  arch: UpdateArch.x64,
  kind: UpdateAssetKind.innoInstaller,
);

const UpdateAssetKey windowsPortableKey = UpdateAssetKey(
  platform: UpdatePlatform.windows,
  arch: UpdateArch.x64,
  kind: UpdateAssetKind.portableZip,
);

const UpdateAssetKey linuxAppImageKey = UpdateAssetKey(
  platform: UpdatePlatform.linux,
  arch: UpdateArch.x64,
  kind: UpdateAssetKind.appImage,
);

const UpdateAssetKey linuxDebKey = UpdateAssetKey(
  platform: UpdatePlatform.linux,
  arch: UpdateArch.x64,
  kind: UpdateAssetKind.deb,
);

const UpdateAssetKey linuxPortableKey = UpdateAssetKey(
  platform: UpdatePlatform.linux,
  arch: UpdateArch.x64,
  kind: UpdateAssetKind.portableZip,
);

const UpdateAssetKey macosDmgKey = UpdateAssetKey(
  platform: UpdatePlatform.macos,
  arch: UpdateArch.universal,
  kind: UpdateAssetKind.dmg,
);
