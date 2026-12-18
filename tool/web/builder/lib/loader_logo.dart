import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

const String loaderLogoMasterRelativePath = 'assets/logo/logo.png';
const String loaderLogoBeginMarker = '<!--SSB_LOADER_LOGO_BEGIN-->';
const String loaderLogoEndMarker = '<!--SSB_LOADER_LOGO_END-->';
const String loaderLogoId = 'ssb-loader-logo';
const int loaderLogoSize = 128;
const int loaderLogoDisplaySize = 64;
const String loaderLogoRepairCommand =
    '(cd tool/web/builder && dart run bin/loader_logo.dart --write)';
const String _pngDataUriPrefix = 'data:image/png;base64,';

class LoaderLogoException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}

class LoaderLogoData {
  const new({
    required this.sourceSha256,
    required this.pngBytes,
    required this.pngBase64,
    required this.rgbaBytes,
  });

  final String sourceSha256;
  final Uint8List pngBytes;
  final String pngBase64;
  final Uint8List rgbaBytes;
}

class LoaderLogoValidation {
  const new({
    required this.targetPath,
    required this.sourceSha256,
    required this.embeddedPngByteLength,
  });

  final String targetPath;
  final String sourceSha256;
  final int embeddedPngByteLength;
}

class LoaderLogoWriteResult {
  const new({required this.validation, required this.changed});

  final LoaderLogoValidation validation;
  final bool changed;
}

class _LoaderLogoStructure {
  const new({required this.beginEnd, required this.endStart});

  final int beginEnd;
  final int endStart;
}

LoaderLogoData loadLoaderLogo(String repoRoot) {
  final masterPath = p.join(repoRoot, loaderLogoMasterRelativePath);
  final file = File(masterPath);
  if (!file.existsSync()) {
    throw _masterFailure(masterPath, 'file does not exist');
  }

  Uint8List sourceBytes;
  try {
    sourceBytes = file.readAsBytesSync();
  } on FileSystemException catch (error) {
    throw _masterFailure(masterPath, 'could not read file: ${error.message}');
  }
  final sourceSha256 = sha256.convert(sourceBytes).toString();

  img.Image? decoded;
  try {
    decoded = img.decodePng(sourceBytes);
  } on Object catch (error) {
    throw _masterFailure(masterPath, 'could not decode PNG: $error');
  }
  if (decoded == null) {
    throw _masterFailure(masterPath, 'not a valid PNG image');
  }
  if (decoded.width != decoded.height) {
    throw _masterFailure(
      masterPath,
      'expected a square image, got ${decoded.width}x${decoded.height}',
    );
  }
  if (decoded.width < loaderLogoSize) {
    throw _masterFailure(
      masterPath,
      'expected at least ${loaderLogoSize}x$loaderLogoSize pixels, got '
      '${decoded.width}x${decoded.height}',
    );
  }

  try {
    final resized = img.copyResize(
      decoded,
      width: loaderLogoSize,
      height: loaderLogoSize,
      interpolation: img.Interpolation.average,
    );
    final pngBytes = img.encodePng(resized, level: 9);
    return LoaderLogoData(
      sourceSha256: sourceSha256,
      pngBytes: pngBytes,
      pngBase64: base64Encode(pngBytes),
      rgbaBytes: resized.getBytes(order: img.ChannelOrder.rgba),
    );
  } on Object catch (error) {
    throw _masterFailure(masterPath, 'could not resize or encode PNG: $error');
  }
}

LoaderLogoValidation checkLoaderLogoSource(String repoRoot) {
  return checkLoaderLogoHtmlFile(
    repoRoot,
    p.join(repoRoot, 'web', 'index.html'),
  );
}

LoaderLogoValidation checkLoaderLogoHtmlFile(String repoRoot, String htmlPath) {
  final file = File(htmlPath);
  if (!file.existsSync()) {
    throw _htmlFailure(htmlPath, 'file does not exist');
  }

  final logo = loadLoaderLogo(repoRoot);
  String html;
  try {
    html = file.readAsStringSync();
  } on FileSystemException catch (error) {
    throw _htmlFailure(htmlPath, 'could not read file: ${error.message}');
  }
  return validateLoaderLogoHtml(targetPath: htmlPath, html: html, logo: logo);
}

LoaderLogoWriteResult writeLoaderLogoSource(String repoRoot) {
  final targetPath = p.join(repoRoot, 'web', 'index.html');
  final file = File(targetPath);
  if (!file.existsSync()) {
    throw _htmlFailure(targetPath, 'file does not exist');
  }

  String html;
  try {
    html = file.readAsStringSync();
  } on FileSystemException catch (error) {
    throw _htmlFailure(targetPath, 'could not read file: ${error.message}');
  }

  final logo = loadLoaderLogo(repoRoot);
  final structure = _parseLoaderLogoStructure(html, targetPath);
  final updated = html.replaceRange(
    structure.beginEnd,
    structure.endStart,
    _replacementContent(logo),
  );
  final validation = validateLoaderLogoHtml(
    targetPath: targetPath,
    html: updated,
    logo: logo,
  );
  final changed = updated != html;
  if (changed) {
    try {
      file.writeAsStringSync(updated);
    } on FileSystemException catch (error) {
      throw _htmlFailure(targetPath, 'could not write file: ${error.message}');
    }
  }
  return LoaderLogoWriteResult(validation: validation, changed: changed);
}

LoaderLogoValidation validateLoaderLogoHtml({
  required String targetPath,
  required String html,
  required LoaderLogoData logo,
}) {
  final structure = _parseLoaderLogoStructure(html, targetPath);
  final region = html.substring(structure.beginEnd, structure.endStart);
  if (RegExp(r'<svg\b', caseSensitive: false).hasMatch(region)) {
    throw _htmlFailure(
      targetPath,
      'old SVG remains between the loader logo markers',
    );
  }

  final imgMatches = RegExp(
    r'<img\b[^>]*>',
    caseSensitive: false,
  ).allMatches(region).toList();
  if (imgMatches.isEmpty) {
    throw _htmlFailure(
      targetPath,
      'missing loader logo <img> between the markers',
    );
  }
  if (imgMatches.length > 1) {
    throw _htmlFailure(
      targetPath,
      'expected exactly one loader logo <img>, found ${imgMatches.length}',
    );
  }

  final imgMatch = imgMatches.single;
  if (region.substring(0, imgMatch.start).trim().isNotEmpty ||
      region.substring(imgMatch.end).trim().isNotEmpty) {
    throw _htmlFailure(
      targetPath,
      'unexpected content between the loader logo markers',
    );
  }
  final tag = imgMatch.group(0);
  if (tag == null) {
    throw _htmlFailure(targetPath, 'malformed loader logo <img>');
  }

  final attributes = _parseImgAttributes(tag, targetPath);
  _validateImgAttributes(attributes, targetPath, logo);
  final src = attributes['src']!;
  final payload = src.substring(_pngDataUriPrefix.length);
  final pngBytes = _decodeBase64Payload(payload, targetPath);
  final decoded = _decodeEmbeddedPng(pngBytes, targetPath);
  if (decoded.width != loaderLogoSize || decoded.height != loaderLogoSize) {
    throw _htmlFailure(
      targetPath,
      'embedded loader logo must be ${loaderLogoSize}x$loaderLogoSize, got '
      '${decoded.width}x${decoded.height}',
    );
  }
  final actualRgba = decoded.getBytes(order: img.ChannelOrder.rgba);
  if (!_bytesEqual(actualRgba, logo.rgbaBytes)) {
    throw _htmlFailure(
      targetPath,
      'embedded loader logo pixels do not match assets/logo/logo.png',
    );
  }

  return LoaderLogoValidation(
    targetPath: targetPath,
    sourceSha256: logo.sourceSha256,
    embeddedPngByteLength: pngBytes.length,
  );
}

_LoaderLogoStructure _parseLoaderLogoStructure(String html, String targetPath) {
  final loaderMatches = RegExp(
    r'''<[a-zA-Z][a-zA-Z0-9-]*\b[^>]*\bid\s*=\s*["']ssb-loader["'][^>]*>''',
    caseSensitive: false,
  ).allMatches(html).toList();
  if (loaderMatches.isEmpty) {
    throw _htmlFailure(targetPath, 'missing the #ssb-loader container');
  }
  if (loaderMatches.length > 1) {
    throw _htmlFailure(targetPath, 'found multiple #ssb-loader containers');
  }
  final loaderTag = loaderMatches.single;

  final titleMatches =
      RegExp(
        r'''<[a-zA-Z][a-zA-Z0-9-]*\b[^>]*\bclass\s*=\s*["']([^"']*)["'][^>]*>''',
        caseSensitive: false,
      ).allMatches(html).where((match) {
        final classes = (match.group(1) ?? '').split(RegExp(r'\s+'));
        return classes.contains('ssb-title');
      }).toList();
  if (titleMatches.isEmpty) {
    throw _htmlFailure(targetPath, 'missing the .ssb-title element');
  }
  if (titleMatches.length > 1) {
    throw _htmlFailure(targetPath, 'found multiple .ssb-title elements');
  }
  final titleTag = titleMatches.single;
  if (loaderTag.end > titleTag.start) {
    throw _htmlFailure(targetPath, '#ssb-loader must precede .ssb-title');
  }

  final beginStart = _singleMarkerIndex(
    html,
    loaderLogoBeginMarker,
    'begin',
    targetPath,
  );
  final endStart = _singleMarkerIndex(
    html,
    loaderLogoEndMarker,
    'end',
    targetPath,
  );
  if (beginStart >= endStart) {
    throw _htmlFailure(
      targetPath,
      'loader logo begin marker must precede the end marker',
    );
  }
  final beginEnd = beginStart + loaderLogoBeginMarker.length;
  final endEnd = endStart + loaderLogoEndMarker.length;
  if (beginStart < loaderTag.end || endEnd > titleTag.start) {
    throw _htmlFailure(
      targetPath,
      'loader logo markers must sit between #ssb-loader and .ssb-title',
    );
  }

  final outsideBefore = html.substring(loaderTag.end, beginStart);
  final outsideAfter = html.substring(endEnd, titleTag.start);
  final strayIcon = RegExp(r'<(?:svg|img)\b', caseSensitive: false);
  if (strayIcon.hasMatch(outsideBefore) || strayIcon.hasMatch(outsideAfter)) {
    throw _htmlFailure(
      targetPath,
      'old SVG or a second icon remains outside the loader logo markers',
    );
  }

  return _LoaderLogoStructure(beginEnd: beginEnd, endStart: endStart);
}

int _singleMarkerIndex(
  String html,
  String marker,
  String label,
  String targetPath,
) {
  final first = html.indexOf(marker);
  if (first < 0) {
    throw _htmlFailure(targetPath, 'missing $label marker $marker');
  }
  if (html.indexOf(marker, first + marker.length) >= 0) {
    throw _htmlFailure(targetPath, 'duplicate $label marker $marker');
  }
  return first;
}

Map<String, String> _parseImgAttributes(String tag, String targetPath) {
  final inner = tag.substring(4, tag.length - 1);
  final attributePattern = RegExp(
    r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  final attributes = <String, String>{};
  var cursor = 0;
  for (final match in attributePattern.allMatches(inner)) {
    if (inner.substring(cursor, match.start).trim().isNotEmpty) {
      throw _htmlFailure(targetPath, 'malformed loader logo <img> attributes');
    }
    final name = match.group(1)!.toLowerCase();
    if (attributes.containsKey(name)) {
      throw _htmlFailure(targetPath, 'duplicate loader logo attribute "$name"');
    }
    attributes[name] = match.group(2) ?? match.group(3) ?? '';
    cursor = match.end;
  }
  if (inner.substring(cursor).trim().isNotEmpty) {
    throw _htmlFailure(targetPath, 'malformed loader logo <img> attributes');
  }
  return attributes;
}

void _validateImgAttributes(
  Map<String, String> attributes,
  String targetPath,
  LoaderLogoData logo,
) {
  const expectedNames = <String>{
    'id',
    'width',
    'height',
    'alt',
    'aria-hidden',
    'data-source-sha256',
    'src',
  };
  for (final name in attributes.keys) {
    if (!expectedNames.contains(name)) {
      throw _htmlFailure(
        targetPath,
        'unexpected loader logo attribute "$name"',
      );
    }
  }
  for (final name in expectedNames) {
    if (!attributes.containsKey(name)) {
      throw _htmlFailure(targetPath, 'missing loader logo attribute "$name"');
    }
  }

  _expectAttribute(attributes, 'id', loaderLogoId, targetPath);
  _expectAttribute(attributes, 'width', '$loaderLogoDisplaySize', targetPath);
  _expectAttribute(attributes, 'height', '$loaderLogoDisplaySize', targetPath);
  _expectAttribute(attributes, 'alt', '', targetPath);
  _expectAttribute(attributes, 'aria-hidden', 'true', targetPath);
  _expectAttribute(
    attributes,
    'data-source-sha256',
    logo.sourceSha256,
    targetPath,
  );
  final src = attributes['src']!;
  if (!src.startsWith(_pngDataUriPrefix)) {
    throw _htmlFailure(
      targetPath,
      'loader logo src must be an inline PNG data URI',
    );
  }
}

void _expectAttribute(
  Map<String, String> attributes,
  String name,
  String expected,
  String targetPath,
) {
  final actual = attributes[name];
  if (actual != expected) {
    throw _htmlFailure(
      targetPath,
      'loader logo attribute $name must be "$expected", got "$actual"',
    );
  }
}

Uint8List _decodeBase64Payload(String payload, String targetPath) {
  if (payload.isEmpty ||
      payload.length % 4 != 0 ||
      payload.trim() != payload ||
      !RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(payload)) {
    throw _htmlFailure(targetPath, 'loader logo src is not valid base64');
  }
  try {
    return base64Decode(payload);
  } on FormatException catch (error) {
    throw _htmlFailure(
      targetPath,
      'loader logo src is not valid base64: ${error.message}',
    );
  }
}

img.Image _decodeEmbeddedPng(Uint8List bytes, String targetPath) {
  img.Image? decoded;
  try {
    decoded = img.decodePng(bytes);
  } on Object catch (error) {
    throw _htmlFailure(
      targetPath,
      'embedded loader logo is not a valid PNG: $error',
    );
  }
  if (decoded == null) {
    throw _htmlFailure(targetPath, 'embedded loader logo is not a valid PNG');
  }
  return decoded;
}

bool _bytesEqual(Uint8List left, Uint8List right) {
  if (left.length != right.length) {
    return false;
  }
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) {
      return false;
    }
  }
  return true;
}

String _replacementContent(LoaderLogoData logo) {
  final line =
      '    <img id="$loaderLogoId" width="$loaderLogoDisplaySize" '
      'height="$loaderLogoDisplaySize" alt="" aria-hidden="true" '
      'data-source-sha256="${logo.sourceSha256}" '
      'src="$_pngDataUriPrefix${logo.pngBase64}">';
  return '\n$line\n    ';
}

LoaderLogoException _masterFailure(String path, String reason) {
  return LoaderLogoException(
    'Loader logo master check failed for $path: $reason.\n'
    'Fix: update assets/logo/logo.png and run $loaderLogoRepairCommand.',
  );
}

LoaderLogoException _htmlFailure(String targetPath, String reason) {
  return LoaderLogoException(
    'Loader logo check failed for $targetPath: $reason.\n'
    'Fix: run $loaderLogoRepairCommand, then rebuild the web bundle if this '
    'is a build artifact.',
  );
}
