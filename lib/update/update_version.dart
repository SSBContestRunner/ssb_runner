enum ReleaseKind { stable, alpha, beta, rc }

final RegExp _releaseTagPattern = RegExp(
  r'^v(\d+)\.(\d{1,2})\.(\d{1,2})(?:-(alpha|beta|rc)(\d{1,3}))?$',
);

final RegExp _coreVersionPattern = RegExp(r'^(\d+)\.(\d{1,2})\.(\d{1,2})$');

/// Parsed prerelease kind and serial number.
class PrereleaseId {
  const new({required this.kind, required this.serial});

  final ReleaseKind kind;
  final int serial;
}

/// Parsed core version and prerelease identity of a release tag.
class ReleaseVersion {
  const new({
    required this.major,
    required this.minor,
    required this.patch,
    this.prerelease,
  });

  final int major;
  final int minor;
  final int patch;
  final PrereleaseId? prerelease;

  ReleaseKind get kind => prerelease?.kind ?? ReleaseKind.stable;

  int? get serial => prerelease?.serial;

  String get core => '$major.$minor.$patch';

  bool get isPrerelease => prerelease != null;

  String get tag {
    if (!isPrerelease) {
      return 'v$core';
    }
    final number = (serial ?? 0).toString().padLeft(2, '0');
    return 'v$core-${kind.name}$number';
  }

  /// Compares the numeric core only.
  int compareCore(ReleaseVersion other) {
    final majorOrder = major.compareTo(other.major);
    if (majorOrder != 0) {
      return majorOrder;
    }
    final minorOrder = minor.compareTo(other.minor);
    if (minorOrder != 0) {
      return minorOrder;
    }
    return patch.compareTo(other.patch);
  }

  /// Semver ordering: stable sorts above prereleases of the same core.
  int compareTo(ReleaseVersion other) {
    final coreOrder = compareCore(other);
    if (coreOrder != 0) {
      return coreOrder;
    }
    return _comparePrerelease(other);
  }

  int _comparePrerelease(ReleaseVersion other) {
    if (!isPrerelease || !other.isPrerelease) {
      return _compareStablePresence(other);
    }
    final kindOrder = kind.index.compareTo(other.kind.index);
    if (kindOrder != 0) {
      return kindOrder;
    }
    return (serial ?? 0).compareTo(other.serial ?? 0);
  }

  int _compareStablePresence(ReleaseVersion other) {
    if (!isPrerelease && !other.isPrerelease) {
      return 0;
    }
    return isPrerelease ? -1 : 1;
  }

  /// Checks the `MM_NN_PP_BBB` build number formula for this core version.
  bool isValidBuildNumber(int buildNumber) {
    if (buildNumber <= 0 || minor > 99 || patch > 99) {
      return false;
    }
    final serialPart = buildNumber % 1000;
    final expected = ((major * 100 + minor) * 100 + patch) * 1000 + serialPart;
    return expected == buildNumber;
  }
}

/// Parses a new-format release tag such as `v0.4.0-alpha03`.
///
/// Legacy tags (`v0.3.0-alpha-04`) return null and are never update targets.
ReleaseVersion? parseReleaseTag(String tag) {
  final match = _releaseTagPattern.firstMatch(tag);
  if (match == null) {
    return null;
  }
  final major = int.parse(match.group(1)!);
  final minor = int.parse(match.group(2)!);
  final patch = int.parse(match.group(3)!);
  final prerelease = _parsePrerelease(match.group(4), match.group(5));
  if (match.group(4) != null && prerelease == null) {
    return null;
  }
  return ReleaseVersion(
    major: major,
    minor: minor,
    patch: patch,
    prerelease: prerelease,
  );
}

PrereleaseId? _parsePrerelease(String? kindName, String? serialText) {
  if (kindName == null || serialText == null) {
    return null;
  }
  final serial = int.parse(serialText);
  if (serial <= 0 || serial > 999) {
    return null;
  }
  final kind = ReleaseKind.values.firstWhere((value) => value.name == kindName);
  return PrereleaseId(kind: kind, serial: serial);
}

/// Parses the three-component version reported by package metadata.
ReleaseVersion? parseCoreVersion(String? raw) {
  if (raw == null) {
    return null;
  }
  final match = _coreVersionPattern.firstMatch(raw.trim());
  if (match == null) {
    return null;
  }
  return ReleaseVersion(
    major: int.parse(match.group(1)!),
    minor: int.parse(match.group(2)!),
    patch: int.parse(match.group(3)!),
  );
}

/// Parses a positive decimal build number, or returns null.
int? parseBuildNumber(String? raw) {
  if (raw == null) {
    return null;
  }
  final value = int.tryParse(raw.trim());
  if (value == null || value <= 0) {
    return null;
  }
  return value;
}
