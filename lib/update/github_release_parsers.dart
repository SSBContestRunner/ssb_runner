import 'dart:convert';

import 'package:xml/xml.dart';

/// Extracts tag names from a GitHub `releases.atom` feed.
///
/// Entries without a tag-shaped alternate link are skipped; legacy tags stay
/// in the list and are filtered by the caller.
List<String> parseAtomTags(String xml, {int maxEntries = 20}) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xml);
  } on XmlParserException {
    throw const FormatException('invalid Atom XML');
  }
  final root = document.rootElement;
  if (root.name.local != 'feed') {
    throw const FormatException('Atom root is not a feed');
  }
  final tags = <String>[];
  for (final entry in root.childElements) {
    if (tags.length >= maxEntries) {
      break;
    }
    if (entry.name.local != 'entry') {
      continue;
    }
    final tag = _tagOfEntry(entry);
    if (tag != null && tag.isNotEmpty) {
      tags.add(tag);
    }
  }
  return tags;
}

String? _tagOfEntry(XmlElement entry) {
  final link = _alternateHref(entry);
  if (link != null) {
    return _tagFromPath(link);
  }
  return _fallbackIdTag(entry);
}

String? _alternateHref(XmlElement entry) {
  for (final child in entry.childElements) {
    if (child.name.local != 'link' ||
        child.getAttribute('rel') != 'alternate') {
      continue;
    }
    final href = child.getAttribute('href');
    if (href != null) {
      return href;
    }
  }
  return null;
}

String? _fallbackIdTag(XmlElement entry) {
  for (final child in entry.childElements) {
    if (child.name.local == 'id') {
      final id = child.innerText.trim();
      final slash = id.lastIndexOf('/');
      return slash < 0 ? null : id.substring(slash + 1);
    }
  }
  return null;
}

String? _tagFromPath(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null) {
    return null;
  }
  final segments = uri.pathSegments;
  final marker = segments.lastIndexOf('tag');
  if (marker < 0 || marker + 1 >= segments.length) {
    return null;
  }
  return segments[marker + 1];
}

/// Extracts non-draft release tags from a GitHub REST releases payload.
List<String> parseReleasesPayload(Object? decoded, {int maxEntries = 20}) {
  if (decoded is! List<Object?>) {
    throw const FormatException('releases payload must be a list');
  }
  final tags = <String>[];
  for (final item in decoded) {
    if (tags.length >= maxEntries) {
      break;
    }
    if (item is! Map<String, Object?> || item['draft'] == true) {
      continue;
    }
    final tag = item['tag_name'];
    if (tag is String && tag.isNotEmpty) {
      tags.add(tag);
    }
  }
  return tags;
}

/// Extracts `tag_name` from the GitHub `/releases/latest` payload.
String? parseLatestReleasePayload(Object? decoded) {
  if (decoded is! Map<String, Object?>) {
    return null;
  }
  final tag = decoded['tag_name'];
  if (tag is! String || tag.isEmpty) {
    return null;
  }
  return tag;
}

/// Decodes a UTF-8 JSON body for the release parsers.
Object? decodeUpdateJson(List<int> bytes) {
  try {
    return jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const FormatException('invalid JSON payload');
  }
}
