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
  bool _editingFolders = false;
  String? _error;

  bool get _locked => _busy || _editingFolders;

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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sectionStyle = theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);
    final syncEnabled = !_locked && device != null && _roots.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ResponsiveListView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            children: [
              Text(photoArchiveText('Sync', '同步'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 20),
              Text(photoArchiveText('Windows computer', 'Windows 电脑'), style: sectionStyle),
              const SizedBox(height: 6),
              _SyncSurface(
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
                  child: Row(
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(color: colors.secondaryContainer, borderRadius: BorderRadius.circular(10)),
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: Icon(Icons.computer_outlined, size: 20, color: colors.onSecondaryContainer),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            isExpanded: true,
                            itemHeight: null,
                            value: device?.fingerprint,
                            hint: Text(
                              devices.isEmpty ? photoArchiveText('No computer found', '未发现电脑') : photoArchiveText('Select a computer', '选择电脑'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                            items: [
                              for (final candidate in devices.values)
                                DropdownMenuItem(
                                  value: candidate.fingerprint,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    child: _SyncDeviceLabel(candidate, maxAliasLines: null),
                                  ),
                                ),
                            ],
                            selectedItemBuilder: (_) => [for (final candidate in devices.values) _SyncDeviceLabel(candidate)],
                            onChanged: _locked ? null : (value) => setState(() => _fingerprint = value),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: photoArchiveText('Refresh nearby devices', '刷新附近设备'),
                        onPressed: _locked ? null : _scan,
                        icon: const Icon(Icons.refresh, size: 21),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(photoArchiveText('Phone folders', '手机来源文件夹'), style: sectionStyle),
              const SizedBox(height: 6),
              _SyncSurface(
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_roots.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 4),
                          child: Text(photoArchiveText('Add a folder that contains photos or videos.', '添加包含照片或视频的文件夹。')),
                        ),
                      for (final root in _roots) ...[
                        ListTile(
                          minTileHeight: 49,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.folder_outlined, size: 21, color: colors.onSurfaceVariant),
                          title: Text(root, style: theme.textTheme.bodyLarge),
                          trailing: IconButton(
                            tooltip: photoArchiveText('Remove folder', '移除文件夹'),
                            onPressed: _locked ? null : () => _changeFolders(replace: _roots.where((path) => path != root).toList()),
                            icon: const Icon(Icons.remove_circle_outline, size: 20),
                          ),
                        ),
                        Divider(height: 1, color: colors.outlineVariant),
                      ],
                      Wrap(
                        spacing: 4,
                        children: [
                          TextButton.icon(
                            onPressed: _locked ? null : () => _changeFolders(),
                            icon: const Icon(Icons.create_new_folder_outlined, size: 19),
                            label: Text(photoArchiveText('Add folder', '添加文件夹')),
                          ),
                          if (!listEquals(_roots, photoArchiveRoots))
                            TextButton(
                              onPressed: _locked ? null : () => _changeFolders(replace: photoArchiveRoots),
                              child: Text(photoArchiveText('Restore defaults', '恢复默认')),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(photoArchiveText('Excluded folders', '排除目录'), style: sectionStyle),
                  TextButton.icon(
                    onPressed: _locked ? null : () => _changeFolders(exclude: true),
                    icon: const Icon(Icons.folder_open_outlined, size: 19),
                    label: Text(photoArchiveText('Choose excluded folder', '选择排除目录')),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Semantics(
                label: photoArchiveText('Excluded folders', '排除目录'),
                child: TextField(
                  controller: _exclusions,
                  enabled: !_locked,
                  minLines: 2,
                  maxLines: 6,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.none,
                  style: theme.textTheme.bodyMedium,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: colors.surfaceContainerLow,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: colors.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: colors.primary, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                photoArchiveText('One folder path per line, e.g. Pictures/Insta360', '每行一个目录，比如 Pictures/Insta360'),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: ResponsiveListView.defaultMaxWidth),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: colors.error)),
                      ),
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: LinearProgressIndicator(),
                      ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 49)),
                      onPressed: syncEnabled ? () => _backup(device, fullComparison: false) : null,
                      icon: const Icon(Icons.sync, size: 20),
                      label: Text(photoArchiveText('Sync now', '开始同步')),
                    ),
                    TextButton(
                      onPressed: syncEnabled ? () => _backup(device, fullComparison: true) : null,
                      child: Text(photoArchiveText('Run a full comparison', '完整核对')),
                    ),
                  ],
                ),
              ),
            ),
          ),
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

  Future<void> _changeFolders({List<String>? replace, bool exclude = false}) async {
    if (_locked) {
      return;
    }
    final persistence = context.ref.read(persistenceProvider);
    setState(() {
      _editingFolders = true;
      _error = null;
    });
    try {
      final picked = replace == null ? await android_channel.pickArchiveSourceDirectory() : null;
      if (!mounted || (replace == null && picked == null)) {
        return;
      }
      if (exclude) {
        final previous = _exclusions.text;
        final updated = appendPhotoArchiveExclusion(previous, picked!);
        if (updated != previous) {
          _exclusions.value = TextEditingValue(
            text: updated,
            selection: TextSelection.collapsed(offset: updated.length),
          );
        }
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
        final message = switch (error) {
          PlatformException(code: 'ARCHIVE_UNSUPPORTED') => photoArchiveText('Sync requires Android 11 or later.', '同步需要 Android 11 或更新版本。'),
          FormatException() when exclude => photoArchiveText(
            'This path cannot be added to the exclusions. Choose another folder.',
            '此路径无法加入排除目录，请选择其他文件夹。',
          ),
          _ => photoArchiveText('Choose a folder under internal storage.', '请选择手机内部存储中的文件夹。'),
        };
        setState(() => _error = message);
      }
    } finally {
      if (mounted) {
        setState(() => _editingFolders = false);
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

class _SyncSurface extends StatelessWidget {
  final Widget child;

  const _SyncSurface({required this.child});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    );
  }
}

class _SyncDeviceLabel extends StatelessWidget {
  final Device device;
  final int? maxAliasLines;

  const _SyncDeviceLabel(this.device, {this.maxAliasLines = 2});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          device.alias,
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          maxLines: maxAliasLines,
          overflow: maxAliasLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(device.ip ?? '', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant), maxLines: 1),
        ),
      ],
    );
  }
}
