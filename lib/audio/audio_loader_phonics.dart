part of 'audio_loader.dart';

const List<String> _alphabetPhonicLetters = [
  'D',
  'E',
  'G',
  'H',
  'K',
  'O',
  'P',
  'S',
  'T',
];

/// Characters a callsign or serial can contain, used by [AudioLoader.warmUp].
const String _warmUpCharacters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/';

/// Common exchange phrases warmed up alongside the callsign characters.
///
/// The first group exists in `Global/Common`; the second group is repeated by
/// every regional accent. The asset manifest filters out the ones an accent
/// does not ship; this list is only the no-manifest fallback (design §2.3).
const List<String> _commonClipNames = <String>[
  'AGN',
  'BEFORE',
  'CONTEST',
  'CQ',
  'EXCH',
  'NO_COPY',
  'NR',
  'PORTABLE',
  'TU_QRZ',
  '5_9',
  '59',
  'Again',
  'ONE_MORE_TIME',
  'ROGER_YOU_ARE_59',
  'slash',
];

/// Phonic-directory resolution and warm-up path planning.
extension _PhonicResolution on AudioLoader {
  List<String> _resolveDirsForRound(
    String accentDir,
    PhonicType phonicType,
    String text,
  ) {
    final key = _phonicDirsKey(accentDir, text, phonicType);
    final locked = _roundLockedDirs[key];
    if (locked != null) {
      return locked;
    }
    final dirs = _resolveDirsNow(accentDir, text, phonicType);
    _roundLockedDirs[key] = dirs;
    return dirs;
  }

  List<String> _resolveDirsNow(
    String accentDir,
    String text,
    PhonicType phonicType,
  ) => [
    for (final char in text.characters)
      _charToPhonicDir(accentDir, phonicType, char),
  ];

  String _phonicDirsKey(String accentDir, String text, PhonicType phonicType) =>
      '$accentDir|${phonicType.name}|$text';

  String _charToPhonicDir(String assetDir, PhonicType phonicType, String char) {
    if (char == '/') {
      return 'Common';
    }
    if (char.isNumber()) {
      return 'Number';
    }
    return _obtainPhonicDirByType(assetDir, phonicType, char);
  }

  String _audioPathForDir(String dir, String char) {
    if (dir == 'Common') {
      return 'Common/PORTABLE.mp3';
    }
    return '$dir/${char.toUpperCase()}.mp3';
  }

  String _obtainPhonicDirByType(
    String assetDir,
    PhonicType phonicType,
    String char,
  ) {
    if (assetDir == myAudioAccentDir) {
      return 'ICAO';
    }

    switch (phonicType) {
      case PhonicType.standard:
        return 'ICAO';
      case PhonicType.location:
        return 'Location';
      case PhonicType.mixed:
        return _obtainRandomPhonicType(assetDir, char);
    }
  }

  /// Whether [accentDir] ships an `Alphabet/<char>.mp3` clip.
  ///
  /// The manifest is authoritative; before it loads (or in tests without one)
  /// the static letter table is used.
  bool _supportsAlphabet(String accentDir, String char) {
    final letters = _alphabetLetters[accentDir];
    if (letters != null) {
      return letters.contains(char.toUpperCase());
    }
    return _alphabetPhonicLetters.contains(char);
  }

  String _obtainRandomPhonicType(String assetDir, String char) {
    final max = _supportsAlphabet(assetDir, char) ? 3 : 2;
    final random = _sessionRandom;
    final type = random != null
        ? random.nextPhonicType(max)
        : Random().nextInt(max);

    switch (type) {
      case 0:
        return 'ICAO';
      case 1:
        return 'Location';
      case 2:
        return 'Alphabet';
      default:
        return 'ICAO';
    }
  }

  /// Every clip path a warm-up of [accentDir] may need.
  List<String> _warmUpPaths(String accentDir, PhonicType phonicType) => [
    for (final char in _warmUpCharacters.split(''))
      for (final dir in _warmUpDirs(accentDir, phonicType, char))
        if (dir != 'Alphabet' || _supportsAlphabet(accentDir, char))
          '$accentDir/${_audioPathForDir(dir, char)}',
  ];

  List<String> _warmUpDirs(
    String accentDir,
    PhonicType phonicType,
    String char,
  ) {
    if (char == '/') {
      return const <String>['Common'];
    }
    if (char.isNumber()) {
      return const <String>['Number'];
    }
    if (accentDir == myAudioAccentDir) {
      return const <String>['ICAO'];
    }

    return switch (phonicType) {
      PhonicType.standard => const <String>['ICAO'],
      PhonicType.location => const <String>['Location'],
      // Mixed picks per character at run time, so all three sets are useful.
      PhonicType.mixed => const <String>['ICAO', 'Location', 'Alphabet'],
    };
  }

  /// Common exchange clips of [accents], from the manifest when available.
  Set<String> _warmUpCommonPaths(
    List<String> accents,
    Set<String>? available,
  ) => <String>{
    for (final accentDir in accents) ..._commonPathsFor(accentDir, available),
  };

  Set<String> _commonPathsFor(String accentDir, Set<String>? available) {
    if (available == null) {
      return <String>{
        for (final name in _commonClipNames) '$accentDir/Common/$name.mp3',
      };
    }
    // Manifest is authoritative: warm every common clip the accent ships,
    // including ones the fallback list does not know about.
    return <String>{
      for (final path in available)
        if (path.startsWith('$accentDir/Common/')) path,
    };
  }

  /// Clips that still have to be fetched: present in the manifest, not cached.
  Set<String> _warmUpCanonical(
    List<String> accents,
    PhonicType phonicType,
    Set<String>? available,
  ) {
    final candidates = <String>{
      for (final accentDir in accents) ..._warmUpPaths(accentDir, phonicType),
      ..._warmUpCommonPaths(accents, available),
    };
    return <String>{
      for (final path in candidates)
        if ((available == null || available.contains(path)) &&
            !isPcmCached(path))
          path,
    };
  }
}
