import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/model/photo_archive_profile.dart';

void main() {
  test('deduplicates and normalizes folder exclusions without losing the root', () {
    expect(
      parsePhotoArchiveExclusions('  pictures\\Insta360/\nPictures/insta360\nDCIM/DJI Album\n'),
      ['DCIM/DJI Album', 'Pictures/Insta360'],
    );
  });

  test('rejects exclusions that would escape the backup scope', () {
    for (final path in ['DCIM', 'Pictures/../DCIM', '/Pictures/Test', 'Other/Test']) {
      expect(() => parsePhotoArchiveExclusions(path), throwsFormatException);
    }
  });

  test('a checkpoint is reused only for the same computer and directory rules', () {
    const checkpoint = PhotoArchiveCheckpoint(destination: 'backup-id', version: 'media-index-version', generation: 100);
    const profile = PhotoArchiveProfile(fingerprint: 'desktop', checkpoint: checkpoint);
    final stored = PhotoArchiveProfile.decode(profile.encode());

    expect(stored.checkpointFor('desktop', defaultPhotoArchiveExclusions.map((path) => path.toLowerCase()).toList())?.generation, 100);
    expect(stored.checkpointFor('another-desktop', defaultPhotoArchiveExclusions), isNull);
    expect(stored.checkpointFor('desktop', ['DCIM/DJI Album']), isNull);
    expect(PhotoArchiveProfile.decode('broken').checkpoint, isNull);
  });
}
