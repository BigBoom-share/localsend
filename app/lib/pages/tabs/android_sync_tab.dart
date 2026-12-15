import 'dart:async';

import 'package:flutter/foundation.dart';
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

final _logger = Logger('PhotoSync');

class AndroidSyncTab extends StatefulWidget {
  const AndroidSyncTab({super.key});

  @override
  State<AndroidSyncTab> createState() => _AndroidSyncTabState();
}

class _AndroidSyncTabState extends State<AndroidSyncTab> with AutomaticKeepAliveClientMixin<AndroidSyncTab> {
  late final TextEditingController _exclusions;
  late List<String> _roots;
  String? _fingerprint;
  bool _initialized = false;
  bool _busy = false;
  bool _changingSources = false;
  String? _error;

  bool get _locked => _busy || _changingSources;

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) {
      return;
    }
    _initialized = true;
    final profile = PhotoArchiveProfile.decode(context.ref.read(persistenceProvider).getPhotoArchiveProfile());
    _exclusions = TextEditingController(text: profile.exclusions.join('\n'));
    _roots = profile.roots;
    _fingerprint = profile.fingerprint;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.ref.read(nearbyDevicesProvider).allDevices.isEmpty) {
        unawaited(_scan());
      }
    });
  }

  @override
  void dispose() {
    _exclusions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final ref = context.ref;
    final devices = {
      for (final candidate in ref.watch(nearbyDevicesProvider).allDevices.values)
        if (candidate.deviceType == DeviceType.desktop && candidate.ip != null && candidate.https && candidate.fingerprint.isNotEmpty)
          candidate.fingerprint: candidate,
    };
    final fingerprint = _fingerprint ?? (devices.length == 1 ? devices.keys.first : null);
    final device = devices[fingerprint];

    return ResponsiveListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      children: [
        Text(photoArchiveText('Sync', '同步'), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 18),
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
                      devices.isEmpty ? photoArchiveText('No computer found', '未发现电脑') : photoArchiveText('Select a computer', '选择电脑'),
                    ),
                    items: devices.values
                        .map((candidate) => DropdownMenuItem(value: candidate.fingerprint, child: Text('${candidate.alias} (${candidate.ip})')))
                        .toList(),
                    onChanged: _locked ? null : (value) => setState(() => _fingerprint = value),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: photoArchiveText('Refresh nearby devices', '刷新附近设备'),
              onPressed: _locked ? null : _scan,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(photoArchiveText('Phone folders', '手机来源文件夹'), style: Theme.of(context).textTheme.titleMedium),
        if (_roots.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(photoArchiveText('Add a folder that contains photos or videos.', '添加包含照片或视频的文件夹。')),
          ),
        for (final root in _roots)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.folder_outlined),
            title: Text(root),
            trailing: IconButton(
              tooltip: photoArchiveText('Remove folder', '移除文件夹'),
              onPressed: _locked ? null : () => _changeSources(replace: _roots.where((path) => path != root).toList()),
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _locked ? null : () => _changeSources(),
              icon: const Icon(Icons.create_new_folder_outlined),
              label: Text(photoArchiveText('Add folder', '添加文件夹')),
            ),
            if (!listEquals(_roots, photoArchiveRoots))
              TextButton(
                onPressed: _locked ? null : () => _changeSources(replace: photoArchiveRoots),
                child: Text(photoArchiveText('Restore defaults', '恢复默认')),
              ),
          ],
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _exclusions,
          enabled: !_locked,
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
          onPressed: _locked || device == null || _roots.isEmpty ? null : () => _backup(device, fullComparison: false),
          icon: const Icon(Icons.sync),
          label: Text(photoArchiveText('Sync now', '开始同步')),
        ),
        TextButton(
          onPressed: _locked || device == null || _roots.isEmpty ? null : () => _backup(device, fullComparison: true),
          child: Text(photoArchiveText('Run a full comparison', '完整核对')),
        ),
      ],
    );
  }

  Future<void> _scan() async {
    try {
      await context.ref.global.dispatchAsync(StartSmartScan());
    } catch (error, stack) {
      _logger.warning('Could not scan for nearby computers', error, stack);
    }
  }

  Future<void> _changeSources({List<String>? replace}) async {
    if (_locked) {
      return;
    }
    final persistence = context.ref.read(persistenceProvider);
    setState(() {
      _changingSources = true;
      _error = null;
    });
    try {
      final picked = replace == null ? await android_channel.pickArchiveSourceDirectory() : null;
      if (!mounted || (replace == null && picked == null)) {
        return;
      }
      final roots = normalizePhotoArchiveRoots(replace ?? [..._roots, picked!]);
      final saved = PhotoArchiveProfile.decode(persistence.getPhotoArchiveProfile());
      final checkpoint = saved.checkpointFor(fingerprint: saved.fingerprint, roots: roots, exclusions: saved.exclusions);
      await persistence.setPhotoArchiveProfile(
        PhotoArchiveProfile(fingerprint: saved.fingerprint, roots: roots, exclusions: saved.exclusions, checkpoint: checkpoint).encode(),
      );
      if (mounted) {
        setState(() => _roots = roots);
      }
    } catch (error, stack) {
      _logger.warning('Could not change sync folders', error, stack);
      if (mounted) {
        final message = error is PlatformException && error.code == 'ARCHIVE_UNSUPPORTED'
            ? photoArchiveText('Sync requires Android 11 or later.', '同步需要 Android 11 或更新版本。')
            : photoArchiveText('Choose a folder under internal storage.', '请选择手机内部存储中的文件夹。');
        setState(() => _error = message);
      }
    } finally {
      if (mounted) {
        setState(() => _changingSources = false);
      }
    }
  }

  Future<void> _backup(Device target, {required bool fullComparison}) async {
    if (_locked || _roots.isEmpty) {
      return;
    }
    final persistence = context.ref.read(persistenceProvider);
    final sender = context.ref.notifier(sendProvider);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final roots = List<String>.of(_roots);
      final exclusions = parsePhotoArchiveExclusions(_exclusions.text);
      final saved = PhotoArchiveProfile.decode(persistence.getPhotoArchiveProfile());
      final checkpoint = saved.checkpointFor(fingerprint: target.fingerprint, roots: roots, exclusions: exclusions);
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
        roots: roots,
        excludedDirectories: exclusions,
        version: fullComparison ? null : checkpoint?.version,
        generation: fullComparison ? null : checkpoint?.generation,
      );
      if (!mounted) {
        return;
      }

      Future<void> saveProfile(PhotoArchiveCheckpoint? next) => persistence.setPhotoArchiveProfile(
        PhotoArchiveProfile(fingerprint: target.fingerprint, roots: roots, exclusions: exclusions, checkpoint: next).encode(),
      );
      Future<void> recordCheckpoint(String destination) async {
        final current = PhotoArchiveProfile.decode(persistence.getPhotoArchiveProfile());
        if (current.matchesScope(fingerprint: target.fingerprint, roots: roots, exclusions: exclusions)) {
          await saveProfile(PhotoArchiveCheckpoint(destination: destination, version: snapshot.version, generation: snapshot.generation));
        }
      }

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
                content: Text(photoArchiveText('Synced $uploaded files. $existing already present.', '已同步 $uploaded 个文件，跳过 $existing 个已有文件。')),
              ),
            );
          }
        },
      );
    } on FormatException {
      if (mounted) {
        setState(
          () => _error = photoArchiveText('Enter a relative folder path per line, e.g. Pictures/Insta360.', '请逐行输入相对目录，比如 Pictures/Insta360。'),
        );
      }
    } on PlatformException catch (error, stack) {
      _logger.warning('Could not query Android media for photo backup', error, stack);
      if (mounted) {
        setState(() {
          _error = error.code == 'ARCHIVE_UNSUPPORTED'
              ? photoArchiveText('Sync requires Android 11 or later.', '同步需要 Android 11 或更新版本。')
              : photoArchiveText('Could not read the media library. Try again.', '无法读取媒体库，请重试。');
        });
      }
    } catch (error, stack) {
      _logger.warning('Could not start photo backup', error, stack);
      if (mounted) {
        setState(() => _error = photoArchiveText('Could not start sync. Try again.', '无法开始同步，请重试。'));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }
}
