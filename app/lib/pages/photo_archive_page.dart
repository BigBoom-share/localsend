import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/model/photo_archive_profile.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/photo_archive_text.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('PhotoArchive');

class PhotoArchivePage extends StatefulWidget {
  final PhotoArchiveProfile profile;

  const PhotoArchivePage({super.key, required this.profile});

  @override
  State<PhotoArchivePage> createState() => _PhotoArchivePageState();
}

class _PhotoArchivePageState extends State<PhotoArchivePage> {
  late final _exclusions = TextEditingController(text: widget.profile.exclusions.join('\n'));
  late String? _fingerprint = widget.profile.fingerprint;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _exclusions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ref = context.ref;
    final devices = {
      for (final candidate in ref.watch(nearbyDevicesProvider).allDevices.values)
        if (candidate.deviceType == DeviceType.desktop && candidate.ip != null && candidate.https && candidate.fingerprint.isNotEmpty)
          candidate.fingerprint: candidate,
    };
    final fingerprint = _fingerprint ?? (devices.length == 1 ? devices.keys.first : null);
    final device = devices[fingerprint];

    return Scaffold(
      appBar: AppBar(title: Text(photoArchiveText('Photo backup', '照片备份'))),
      body: ResponsiveListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          Text(
            photoArchiveText(
              'Back up DCIM and Pictures. Choose a Photo archive folder in Windows settings first.',
              '备份 DCIM 和 Pictures。首次使用请在 Windows 端设置照片归档目录。',
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: InputDecorator(
                  decoration: InputDecoration(labelText: photoArchiveText('Windows computer', 'Windows 电脑')),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: device?.fingerprint,
                      hint: Text(
                        devices.isEmpty
                            ? photoArchiveText('No nearby HTTPS computer', '未发现开启 HTTPS 的电脑')
                            : photoArchiveText('Select a computer', '选择电脑'),
                      ),
                      items: devices.values
                          .map((candidate) => DropdownMenuItem(value: candidate.fingerprint, child: Text('${candidate.alias} (${candidate.ip})')))
                          .toList(),
                      onChanged: _busy ? null : (value) => setState(() => _fingerprint = value),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: photoArchiveText('Refresh nearby devices', '刷新附近设备'),
                onPressed: _busy ? null : () async => ref.global.dispatchAsync(StartSmartScan()),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _exclusions,
            enabled: !_busy,
            minLines: 2,
            maxLines: 6,
            autocorrect: false,
            textCapitalization: TextCapitalization.none,
            decoration: InputDecoration(
              labelText: photoArchiveText('Excluded folders', '排除目录'),
              helperText: photoArchiveText('One folder path per line, e.g. Pictures/Insta360', '每行一个目录，比如 Pictures/Insta360'),
            ),
          ),
          const SizedBox(height: 20),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          if (_busy) const LinearProgressIndicator(),
          FilledButton.icon(
            onPressed: _busy || device == null ? null : () => _backup(device, fullComparison: false),
            icon: const Icon(Icons.backup_outlined),
            label: Text(photoArchiveText('Back up', '开始备份')),
          ),
          TextButton(
            onPressed: _busy || device == null ? null : () => _backup(device, fullComparison: true),
            child: Text(photoArchiveText('Run a full comparison', '完整核对')),
          ),
        ],
      ),
    );
  }

  Future<void> _backup(Device target, {required bool fullComparison}) async {
    final persistence = context.ref.read(persistenceProvider);
    final sender = context.ref.notifier(sendProvider);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final exclusions = parsePhotoArchiveExclusions(_exclusions.text);
      final saved = PhotoArchiveProfile.decode(persistence.getPhotoArchiveProfile());
      final checkpoint = saved.checkpointFor(target.fingerprint, exclusions);
      if (!await android_channel.requestArchiveMediaAccess()) {
        if (mounted) {
          setState(() => _error = photoArchiveText('Allow access to all photos, videos and original metadata.', '请允许访问全部照片、视频和原始元数据。'));
        }
        return;
      }
      if (!mounted) {
        return;
      }

      final snapshot = await android_channel.queryArchiveMedia(
        roots: photoArchiveRoots,
        excludedDirectories: exclusions,
        version: fullComparison ? null : checkpoint?.version,
        generation: fullComparison ? null : checkpoint?.generation,
      );
      if (!mounted) {
        return;
      }

      Future<void> saveProfile(PhotoArchiveCheckpoint? next) => persistence.setPhotoArchiveProfile(
        PhotoArchiveProfile(fingerprint: target.fingerprint, exclusions: exclusions, checkpoint: next).encode(),
      );
      Future<void> recordCheckpoint(String destination) => saveProfile(
        PhotoArchiveCheckpoint(destination: destination, version: snapshot.version, generation: snapshot.generation),
      );
      await saveProfile(checkpoint);
      if (snapshot.files.isEmpty) {
        if (checkpoint != null) {
          await recordCheckpoint(checkpoint.destination);
        }
        if (messenger.mounted) {
          messenger.showSnackBar(SnackBar(content: Text(photoArchiveText('No new photos or videos.', '没有新增照片或视频。'))));
        }
        return;
      }
      if (!mounted) {
        return;
      }

      await sender.startSession(
        target: target,
        files: [
          for (final file in snapshot.files)
            CrossFile(
              name: file.relativePath,
              fileType: file.mimeType?.startsWith('video/') == true ? FileType.video : FileType.image,
              size: file.size,
              thumbnail: null,
              asset: null,
              path: file.uri,
              bytes: null,
              lastModified: file.lastModified?.toUtc().toIso8601String(),
              lastAccessed: null,
            ),
        ],
        background: false,
        expectedPhotoArchiveDestination: snapshot.fullScan ? null : checkpoint?.destination,
        onPhotoArchiveConfirmed: (destination, uploaded, existing) async {
          await recordCheckpoint(destination);
          if (messenger.mounted) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(photoArchiveText('Backed up $uploaded files. $existing already present.', '已备份 $uploaded 个文件，跳过 $existing 个已有文件。')),
              ),
            );
          }
        },
      );
    } on FormatException {
      if (mounted) {
        setState(() => _error = photoArchiveText('Enter folders under DCIM or Pictures.', '排除目录需位于 DCIM 或 Pictures 下。'));
      }
    } on PlatformException catch (error, stack) {
      _logger.warning('Could not query Android media for photo backup', error, stack);
      if (mounted) {
        setState(() {
          _error = error.code == 'ARCHIVE_UNSUPPORTED'
              ? photoArchiveText('Photo backup requires Android 11 or later.', '照片备份需要 Android 11 或更新版本。')
              : photoArchiveText('Could not read the media library. Try again.', '无法读取媒体库，请重试。');
        });
      }
    } catch (error, stack) {
      _logger.warning('Could not start photo backup', error, stack);
      if (mounted) {
        setState(() => _error = photoArchiveText('Could not start photo backup. Try again.', '无法开始照片备份，请重试。'));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }
}
