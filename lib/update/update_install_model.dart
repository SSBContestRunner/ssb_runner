import 'package:ssb_runner/update/update_asset.dart';
import 'package:ssb_runner/update/update_asset_keys.dart';

/// Detected installation form that decides which asset is installable.
enum InstallForm {
  windowsInno,
  windowsPortable,
  linuxAppImage,
  linuxDeb,
  linuxPortable,
  macosDmg,
  unsupported,
}

/// What the home screen offers once a verified package is ready.
enum UpdateInstallAction {
  installAndRestart,
  openInstaller,
  revealDmg,
  revealZip,
}

/// OS, architecture and executable facts from the host.
class HostFacts {
  const new({
    required this.platform,
    required this.arch,
    required this.executablePath,
  });

  final UpdatePlatform? platform;
  final UpdateArch? arch;
  final String executablePath;
}

/// Install-layout signals probed from the OS.
class InstallSignals {
  const new({this.innoInstallDir, this.appImagePath, this.dpkgOwner});

  /// Registered Inno Setup directory, or null when no entry exists.
  final String? innoInstallDir;

  /// `APPIMAGE` environment value when the app runs from an AppImage.
  final String? appImagePath;

  /// Package that owns the executable according to `dpkg -S`.
  final String? dpkgOwner;
}

/// Combined probe result used by detection and install helpers.
class InstallProfile {
  const new({required this.host, required this.signals});

  final HostFacts host;
  final InstallSignals signals;
}

/// Maps host and install signals to one unambiguous install form.
InstallForm detectInstallForm(InstallProfile profile) {
  final host = profile.host;
  return switch (host.platform) {
    UpdatePlatform.windows => _windowsForm(host, profile.signals),
    UpdatePlatform.linux => _linuxForm(host, profile.signals),
    UpdatePlatform.macos => _macosForm(host),
    null => InstallForm.unsupported,
  };
}

InstallForm _macosForm(HostFacts host) {
  if (host.arch != UpdateArch.arm64) {
    return InstallForm.unsupported;
  }
  return InstallForm.macosDmg;
}

InstallForm _windowsForm(HostFacts host, InstallSignals signals) {
  if (host.arch != UpdateArch.x64) {
    return InstallForm.unsupported;
  }
  final registered = signals.innoInstallDir;
  if (registered == null) {
    return InstallForm.windowsPortable;
  }
  final same = _sameDirectory(registered, _directoryOf(host.executablePath));
  return same ? InstallForm.windowsInno : InstallForm.windowsPortable;
}

InstallForm _linuxForm(HostFacts host, InstallSignals signals) {
  if (host.arch != UpdateArch.x64) {
    return InstallForm.unsupported;
  }
  final appImage = signals.appImagePath;
  final hasAppImage = appImage != null && appImage.isNotEmpty;
  final owner = signals.dpkgOwner;
  if (hasAppImage) {
    return owner == null ? InstallForm.linuxAppImage : InstallForm.unsupported;
  }
  if (owner == null) {
    return InstallForm.linuxPortable;
  }
  return owner == 'ssb-runner' ? InstallForm.linuxDeb : InstallForm.unsupported;
}

/// Action for [form], or null when the host cannot update in place.
UpdateInstallAction? installActionFor(InstallForm form) => switch (form) {
  InstallForm.windowsInno ||
  InstallForm.linuxAppImage => UpdateInstallAction.installAndRestart,
  InstallForm.linuxDeb => UpdateInstallAction.openInstaller,
  InstallForm.macosDmg => UpdateInstallAction.revealDmg,
  InstallForm.windowsPortable ||
  InstallForm.linuxPortable => UpdateInstallAction.revealZip,
  InstallForm.unsupported => null,
};

/// Asset key that must be downloaded for [form].
UpdateAssetKey? assetKeyForForm(InstallForm form) => switch (form) {
  InstallForm.windowsInno => windowsInstallerKey,
  InstallForm.windowsPortable => windowsPortableKey,
  InstallForm.linuxAppImage => linuxAppImageKey,
  InstallForm.linuxDeb => linuxDebKey,
  InstallForm.linuxPortable => linuxPortableKey,
  InstallForm.macosDmg => macosDmgKey,
  InstallForm.unsupported => null,
};

/// Path that an installation replaces or reveals.
String installTargetPath(InstallProfile profile) {
  final form = detectInstallForm(profile);
  if (form == InstallForm.linuxAppImage) {
    return profile.signals.appImagePath!;
  }
  return profile.host.executablePath;
}

/// Stable identity of the current installation for transaction matching.
String installIdentityFor(InstallProfile profile) {
  final form = detectInstallForm(profile);
  final windows = profile.host.platform == UpdatePlatform.windows;
  final path = _canonicalPath(installTargetPath(profile), windows: windows);
  return '${form.name}:$path';
}

String _canonicalPath(String path, {required bool windows}) {
  final normalized = path
      .replaceAll(r'\', '/')
      .replaceFirst(RegExp(r'/+$'), '');
  return windows ? normalized.toLowerCase() : normalized;
}

String _directoryOf(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf(r'\');
  final index = slash > backslash ? slash : backslash;
  return index <= 0 ? path : path.substring(0, index);
}

bool _sameDirectory(String a, String b) =>
    _canonicalPath(a, windows: true) == _canonicalPath(b, windows: true);
