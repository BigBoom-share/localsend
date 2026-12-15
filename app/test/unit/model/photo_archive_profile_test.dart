import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/model/photo_archive_profile.dart';

void main() {
  test('deduplicates folder exclusions case-insensitively without changing the first path spelling', () {
    expect(
      parsePhotoArchiveExclusions('  pictures\\Insta360/\nPictures/insta360\nDCIM/DJI Album\n'),
      ['DCIM/DJI Album', 'pictures/Insta360'],
    );
  });

  test('adds a picked folder without reformatting the draft or adding an equivalent path', () {
    const draft = '  pictures\\Insta360/ \r\n../unfinished\r\n';
    expect(appendPhotoArchiveExclusion(draft, 'Pictures/Insta360'), draft);
    expect(appendPhotoArchiveExclusion(draft, 'DCIM/影石 原片'), '${draft}DCIM/影石 原片');
    expect(appendPhotoArchiveExclusion('', 'DCIM/DJI Export'), 'DCIM/DJI Export');
    expect(appendPhotoArchiveExclusion('Pictures/Insta360', 'DCIM/DJI Export'), 'Pictures/Insta360\nDCIM/DJI Export');
    expect(() => appendPhotoArchiveExclusion(draft, 'DCIM/Folder '), throwsFormatException);
  });

  test('rejects absolute and traversing folder paths', () {
    for (final path in ['Pictures/../DCIM', '/Pictures/Test', 'C:\\Pictures', 'Pictures//Test']) {
      expect(() => parsePhotoArchiveExclusions(path), throwsFormatException);
      expect(() => normalizePhotoArchiveRoots([path]), throwsFormatException);
    }
  });

  test('a checkpoint is reused only for the same computer and directory rules', () {
    const checkpoint = PhotoArchiveCheckpoint(destination: 'backup-id', version: 'media-index-version', generation: 100);
    const profile = PhotoArchiveProfile(fingerprint: 'desktop', checkpoint: checkpoint);
    final stored = PhotoArchiveProfile.decode(profile.encode());

    expect(
      stored.checkpointFor(fingerprint: 'desktop', roots: photoArchiveRoots, exclusions: defaultPhotoArchiveExclusions.reversed.toList())?.generation,
      100,
    );
    expect(stored.checkpointFor(fingerprint: 'another-desktop', roots: photoArchiveRoots, exclusions: defaultPhotoArchiveExclusions), isNull);
    expect(stored.checkpointFor(fingerprint: 'desktop', roots: photoArchiveRoots, exclusions: ['DCIM/DJI Album']), isNull);
    expect(PhotoArchiveProfile.decode('broken').checkpoint, isNull);
  });

  test('existing backup settings migrate to the default DCIM and Pictures sources', () {
    final stored = PhotoArchiveProfile.decode('''
      {"fingerprint":"desktop","exclusions":["DCIM/DJI Album"],
       "checkpoint":{"destination":"archive-id","version":"media-db","generation":12}}
    ''');
    expect(stored.roots, ['DCIM', 'Pictures']);
    expect(stored.checkpointFor(fingerprint: 'desktop', roots: photoArchiveRoots, exclusions: ['DCIM/DJI Album'])?.generation, 12);
  });

  test('changing a selected source invalidates the checkpoint and preserves its relative path', () {
    final roots = normalizePhotoArchiveRoots(['Pictures\\截图', 'Movies/旅行/', 'Pictures/截图']);
    expect(roots, ['Pictures/截图', 'Movies/旅行']);
    expect(normalizePhotoArchiveRoots(['Pictures/ 文件夹 ']), ['Pictures/ 文件夹 ']);
    final stored = PhotoArchiveProfile.decode(
      PhotoArchiveProfile(
        fingerprint: 'desktop',
        roots: roots,
        exclusions: parsePhotoArchiveExclusions('Movies/旅行/导出'),
        checkpoint: const PhotoArchiveCheckpoint(destination: 'archive-id', version: 'media-db', generation: 12),
      ).encode(),
    );
    expect(stored.roots, roots);
    expect(stored.checkpointFor(fingerprint: 'desktop', roots: roots.reversed.toList(), exclusions: ['movies/旅行/导出'])?.generation, 12);
    expect(stored.checkpointFor(fingerprint: 'desktop', roots: ['Pictures/截图'], exclusions: ['Movies/旅行/导出']), isNull);
    expect(stored.checkpointFor(fingerprint: 'desktop', roots: ['pictures/截图', 'Movies/旅行'], exclusions: ['Movies/旅行/导出']), isNull);
    expect(PhotoArchiveProfile.decode(const PhotoArchiveProfile(roots: []).encode()).roots, isEmpty);
  });
}
