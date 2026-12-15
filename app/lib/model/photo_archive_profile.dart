import 'dart:convert';

import 'package:flutter/foundation.dart';

const legacyPhotoArchivePrefix = '__localsend_photo_archive__/';
const photoArchivePrefix = '${legacyPhotoArchivePrefix}sync-v2/';
const photoArchiveRoots = ['DCIM', 'Pictures'];
const defaultPhotoArchiveExclusions = ['DCIM/DJI Album', 'DCIM/DJI Export'];

class PhotoArchiveProfile {
  final String? fingerprint;
  final List<String> roots;
  final List<String> exclusions;
  final PhotoArchiveCheckpoint? checkpoint;

  const PhotoArchiveProfile({this.fingerprint, this.roots = photoArchiveRoots, this.exclusions = defaultPhotoArchiveExclusions, this.checkpoint});

  factory PhotoArchiveProfile.decode(String? stored) {
    if (stored == null) {
      return const PhotoArchiveProfile();
    }
    try {
      if (jsonDecode(stored) case final Map<String, dynamic> data) {
        final rawRoots = data['roots'] as List<dynamic>?;
        final rawExclusions = data['exclusions'] as List<dynamic>?;
        return PhotoArchiveProfile(
          fingerprint: data['fingerprint'] as String?,
          roots: rawRoots == null ? photoArchiveRoots : normalizePhotoArchiveRoots(rawRoots.cast<String>()),
          exclusions: rawExclusions == null ? defaultPhotoArchiveExclusions : parsePhotoArchiveExclusions(rawExclusions.cast<String>().join('\n')),
          checkpoint: PhotoArchiveCheckpoint.fromJson(data['checkpoint']),
        );
      }
    } catch (_) {
      // An unreadable checkpoint requires a fresh comparison.
    }
    return const PhotoArchiveProfile();
  }

  String encode() => jsonEncode({'fingerprint': fingerprint, 'roots': roots, 'exclusions': exclusions, 'checkpoint': checkpoint?.toJson()});

  PhotoArchiveCheckpoint? checkpointFor({required String? fingerprint, required List<String> roots, required List<String> exclusions}) {
    if (matchesScope(fingerprint: fingerprint, roots: roots, exclusions: exclusions)) {
      return checkpoint;
    }
    return null;
  }

  bool matchesScope({required String? fingerprint, required List<String> roots, required List<String> exclusions}) =>
      this.fingerprint == fingerprint &&
      setEquals(this.roots.toSet(), roots.toSet()) &&
      setEquals(this.exclusions.map(_foldPath).toSet(), exclusions.map(_foldPath).toSet());
}

class PhotoArchiveCheckpoint {
  final String destination;
  final String version;
  final int generation;

  const PhotoArchiveCheckpoint({required this.destination, required this.version, required this.generation});

  static PhotoArchiveCheckpoint? fromJson(Object? json) {
    if (json case {'destination': final String destination, 'version': final String version, 'generation': final int generation}) {
      if (destination.isNotEmpty && version.isNotEmpty && generation >= 0) {
        return PhotoArchiveCheckpoint(destination: destination, version: version, generation: generation);
      }
    }
    return null;
  }

  Map<String, Object> toJson() => {'destination': destination, 'version': version, 'generation': generation};
}

String _foldPath(String path) => path.toLowerCase();

List<String> normalizePhotoArchiveRoots(Iterable<String> roots) => {for (final folder in roots) _normalizeFolder(folder)}.toList();

List<String> parsePhotoArchiveExclusions(String input) {
  final paths = <String, String>{};
  for (final line in const LineSplitter().convert(input)) {
    final folder = line.trim();
    if (folder.isEmpty) {
      continue;
    }
    final normalized = _normalizeFolder(folder);
    paths.putIfAbsent(_foldPath(normalized), () => normalized);
  }
  return paths.values.toList()..sort((a, b) => _foldPath(a).compareTo(_foldPath(b)));
}

String appendPhotoArchiveExclusion(String input, String directory) {
  if (directory != directory.trim() || directory.contains('\n') || directory.contains('\r')) {
    throw FormatException('The folder name cannot be represented by one exclusion line', directory);
  }
  final path = _normalizeFolder(directory);
  final key = _foldPath(path);
  for (final line in const LineSplitter().convert(input)) {
    try {
      if (_foldPath(_normalizeFolder(line.trim())) == key) {
        return input;
      }
    } on FormatException {
      // Leave unfinished or invalid manual entries in the editor for the user to fix.
    }
  }
  final separator = input.isEmpty || input.endsWith('\n') || input.endsWith('\r') ? '' : '\n';
  return '$input$separator$path';
}

String _normalizeFolder(String input) {
  final path = input.replaceAll('\\', '/').replaceFirst(RegExp(r'/+$'), '');
  final parts = path.split('/');
  if (parts.any((part) => part.trim().isEmpty || part == '.' || part == '..' || part.contains(':') || part.contains('\x00'))) {
    throw FormatException('Invalid sync folder', input);
  }
  return path;
}
