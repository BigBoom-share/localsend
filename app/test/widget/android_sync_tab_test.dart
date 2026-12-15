import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/model/persistence/color_mode.dart';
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

Future<void> _pumpSyncTab(WidgetTester tester, _TestPersistence persistence, {TextScaler? textScaler}) async {
  await tester.pumpWidget(
    RefenaScope(
      overrides: [
        persistenceProvider.overrideWithValue(persistence),
        nearbyDevicesProvider.overrideWithNotifier((_) => _TestNearbyDevices(persistence)),
      ],
      child: MaterialApp(
        theme: getTheme(ColorMode.system, Colors.teal, Brightness.dark, null, isTv: false),
        builder: textScaler == null
            ? null
            : (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: child!,
              ),
        home: const Scaffold(body: AndroidSyncTab()),
      ),
    ),
  );
  await tester.pumpAndSettle();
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

    await _pumpSyncTab(tester, persistence);

    expect(find.text('DCIM'), findsOneWidget);
    expect(find.text('Pictures'), findsOneWidget);
    expect(find.text('Test computer'), findsOneWidget);
    expect(find.text('192.168.1.2'), findsOneWidget);
    expect(pickerCalls, isEmpty);

    await tester.tap(find.byIcon(Icons.create_new_folder_outlined));
    await tester.pumpAndSettle();

    expect(pickerCalls, ['pickArchiveSourceDirectory']);
    expect(find.text(nestedFolder), findsOneWidget);
    expect(PhotoArchiveProfile.decode(persistence.profile).roots, ['DCIM', 'Pictures', nestedFolder]);
  });

  testWidgets('Excluded folder picker appends to manual input and preserves it on cancel or duplicate', (tester) async {
    const channel = MethodChannel('org.localsend.localsend_app/localsend');
    const draft = '  pictures\\Insta360/ \n../unfinished';
    const newDirectory = 'DCIM/影石 导出';
    final picks = <String?>[null, 'Pictures/Insta360', newDirectory].iterator;
    final persistence = _TestPersistence();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickArchiveSourceDirectory');
      expect(picks.moveNext(), isTrue);
      return picks.current;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await _pumpSyncTab(tester, persistence);
    final field = find.byType(TextField);
    await tester.ensureVisible(field);
    await tester.enterText(field, draft);
    final choose = find.text('Choose excluded folder');
    for (final expected in [draft, draft, '$draft\n$newDirectory']) {
      await tester.ensureVisible(choose);
      await tester.tap(choose);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, expected);
    }
    expect(persistence.profile, isNull);
    expect(find.text('DCIM'), findsOneWidget);
    expect(find.text('Pictures'), findsOneWidget);
  });

  testWidgets('Sync labels do not overlap fields on a narrow display with larger text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpSyncTab(tester, _TestPersistence(), textScaler: const TextScaler.linear(2.5));

    final computerLabel = tester.getRect(find.text('Windows computer'));
    final computerAlias = tester.getRect(find.text('Test computer'));
    final computerIp = tester.getRect(find.text('192.168.1.2'));
    expect(computerLabel.bottom, lessThanOrEqualTo(computerAlias.top));
    expect(computerAlias.bottom, lessThanOrEqualTo(computerIp.top));

    final exclusionField = find.byType(TextField);
    await tester.ensureVisible(exclusionField);
    await tester.pumpAndSettle();
    final exclusionLabel = tester.getRect(find.text('Excluded folders'));
    final exclusionBounds = tester.getRect(exclusionField);
    final exclusionHelp = tester.getRect(find.text('One folder path per line, e.g. Pictures/Insta360'));
    expect(exclusionLabel.bottom, lessThanOrEqualTo(exclusionBounds.top));
    expect(exclusionBounds.bottom, lessThanOrEqualTo(exclusionHelp.top));
    expect(find.text('Sync now').hitTestable(), findsOneWidget);
    expect(find.text('Run a full comparison').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
