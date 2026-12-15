import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/model/photo_archive_profile.dart';
import 'package:localsend_app/model/state/nearby_devices_state.dart';
import 'package:localsend_app/pages/tabs/android_sync_tab.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/logging/discovery_logs_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:refena_flutter/refena_flutter.dart';

class _TestPersistence extends Fake implements PersistenceService {
  String? profile;

  @override
  String? getPhotoArchiveProfile() => profile;

  @override
  Future<void> setPhotoArchiveProfile(String profile) async {
    this.profile = profile;
  }
}

class _UnusedIsolateController extends Fake implements IsolateController {}

class _TestNearbyDevices extends NearbyDevicesService {
  _TestNearbyDevices(PersistenceService persistence)
    : super(isolateController: _UnusedIsolateController(), favoriteService: FavoritesService(persistence), discoveryLogs: DiscoveryLogger());

  @override
  NearbyDevicesState init() => const NearbyDevicesState(
    runningFavoriteScan: false,
    runningIps: {},
    devices: {
      'computer': Device(
        signalingId: null,
        ip: '192.168.1.2',
        version: '2.2',
        port: 53317,
        https: true,
        fingerprint: 'computer',
        alias: 'Test computer',
        deviceModel: 'Windows',
        deviceType: DeviceType.desktop,
        download: false,
        channels: [],
      ),
    },
    signalingDevices: {},
  );
}

void main() {
  testWidgets('Sync tab includes both default folders and saves a chosen nested source', (tester) async {
    const channel = MethodChannel('org.localsend.localsend_app/localsend');
    const nestedFolder = 'Movies/家庭_50%/Trip';
    final persistence = _TestPersistence();
    final messenger = tester.binding.defaultBinaryMessenger;
    final pickerCalls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      pickerCalls.add(call.method);
      return nestedFolder;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      RefenaScope(
        overrides: [
          persistenceProvider.overrideWithValue(persistence),
          nearbyDevicesProvider.overrideWithNotifier((_) => _TestNearbyDevices(persistence)),
        ],
        child: const MaterialApp(home: Scaffold(body: AndroidSyncTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DCIM'), findsOneWidget);
    expect(find.text('Pictures'), findsOneWidget);
    expect(find.text('Test computer (192.168.1.2)'), findsOneWidget);
    expect(pickerCalls, isEmpty);

    await tester.tap(find.byIcon(Icons.create_new_folder_outlined));
    await tester.pumpAndSettle();

    expect(pickerCalls, ['pickArchiveSourceDirectory']);
    expect(find.text(nestedFolder), findsOneWidget);
    expect(PhotoArchiveProfile.decode(persistence.profile).roots, ['DCIM', 'Pictures', nestedFolder]);
  });
}
