import 'dart:convert';

import 'package:flutter/foundation.dart';

const photoArchivePrefix = '__localsend_photo_archive__/';
const photoArchiveRoots = ['DCIM', 'Pictures'];
const defaultPhotoArchiveExclusions = ['DCIM/DJI Album', 'DCIM/DJI Export'];

class PhotoArchiveProfile {
  final String? fingerprint;
  final List<String> exclusions;
  final PhotoArchiveCheckpoint? checkpoint;

  const PhotoArchiveProfile({this.fingerprint, this.exclusions = defaultPhotoArchiveExclusions, this.checkpoint});

  factory PhotoArchiveProfile.decode(String? stored) {
    if (stored == null) {
      return const PhotoArchiveProfile();
    }
    try {
      if (jsonDecode(stored) case {
        'fingerprint': final String fingerprint,
        'exclusions': final List<dynamic> rawExclusions,
        'checkpoint': final checkpoint,
      }) {
        return PhotoArchiveProfile(
          fingerprint: fingerprint,
          exclusions: parsePhotoArchiveExclusions(rawExclusions.cast<String>().join('\n')),
          checkpoint: PhotoArchiveCheckpoint.fromJson(checkpoint),
        );
      }
    } catch (_) {
      // An unreadable checkpoint requires a fresh comparison.
    }
    return const PhotoArchiveProfile();
  }

  String encode() => jsonEncode({'fingerprint': fingerprint, 'exclusions': exclusions, 'checkpoint': checkpoint?.toJson()});

  PhotoArchiveCheckpoint? checkpointFor(String fingerprint, List<String> exclusions) {
    if (this.fingerprint == fingerprint && listEquals(this.exclusions.map(_foldPath).toList(), exclusions.map(_foldPath).toList())) {
      return checkpoint;
    }
    return null;
  }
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

List<String> parsePhotoArchiveExclusions(String input) {
  final paths = <String, String>{};
  for (final line in const LineSplitter().convert(input)) {
    final path = line.trim().replaceAll('\\', '/').replaceFirst(RegExp(r'/+$'), '');
    if (path.isEmpty) {
      continue;
    }
    final parts = path.split('/');
    final root = photoArchiveRoots.where((root) => _foldPath(root) == _foldPath(parts.first)).firstOrNull;
    if (root == null || parts.length < 2 || parts.any((part) => part.isEmpty || part == '.' || part == '..' || part.contains('\x00'))) {
      throw FormatException('Invalid archive folder', line);
    }
    final normalized = [root, ...parts.skip(1)].join('/');
    paths.putIfAbsent(_foldPath(normalized), () => normalized);
  }
  return paths.values.toList()..sort((a, b) => _foldPath(a).compareTo(_foldPath(b)));
}
