import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/model/photo_archive_profile.dart';
import 'package:localsend_app/model/state/settings_state.dart';
import 'package:localsend_app/provider/network/server/controller/receive_controller.dart';
import 'package:localsend_isolates/rust/frb_generated.dart';

class _QuickSaveSettings extends Fake implements SettingsState {
  @override
  final bool quickSave;
  @override
  final bool quickSaveFromFavorites;
  @override
  final bool receiveViaLinkAutoAccept;

  _QuickSaveSettings({
    this.quickSave = false,
    this.quickSaveFromFavorites = false,
    this.receiveViaLinkAutoAccept = false,
  });
}

void main() {
  bool quickSave(
    SettingsState settings, {
    required bool sync,
    bool favorite = false,
    bool web = false,
    bool message = false,
  }) => shouldQuickSaveIncomingTransfer(
    settings: settings,
    archiveRequested: sync,
    isMessageRequest: message,
    senderIsFavorite: favorite,
    webUpload: web,
  );

  test('sync requires explicit approval even when Quick Save is enabled', () {
    final settings = _QuickSaveSettings(quickSave: true);
    expect(quickSave(settings, sync: true), isFalse);
    expect(quickSave(settings, sync: false), isTrue);
    expect(quickSave(settings, sync: false, message: true), isFalse);
  });

  test('sync from a favorite also requires explicit approval', () {
    final settings = _QuickSaveSettings(quickSaveFromFavorites: true);
    expect(quickSave(settings, sync: true, favorite: true), isFalse);
    expect(quickSave(settings, sync: false, favorite: true), isTrue);
    expect(quickSave(settings, sync: false), isFalse);
  });

  test('web auto-accept applies only to ordinary file requests', () {
    final settings = _QuickSaveSettings(receiveViaLinkAutoAccept: true);
    expect(quickSave(settings, sync: true, web: true), isFalse);
    expect(quickSave(settings, sync: false, web: true), isTrue);
    expect(quickSave(settings, sync: false), isFalse);
  });

  test('both generations of photo markers resolve to media paths without the wire marker', () {
    RustLib.initMock(api: _IdentityFilenameApi());
    expect(normalizeMarkedPhotoSyncName('${legacyPhotoArchivePrefix}DCIM/Camera/image.jpg'), 'DCIM/Camera/image.jpg');
    expect(normalizeMarkedPhotoSyncName('${photoArchivePrefix}Movies/旅行/video.mp4'), 'Movies/旅行/video.mp4');
    expect(() => normalizeMarkedPhotoSyncName('Movies/旅行/video.mp4'), throwsFormatException);
    expect(() => normalizeMarkedPhotoSyncName('${photoArchivePrefix}Movies/../video.mp4'), throwsA('Path traversal detected'));
  });
}

class _IdentityFilenameApi extends Fake implements RustLibApi {
  @override
  String crateApiFilenameSanitizeFileName({required String name}) => name;
}
