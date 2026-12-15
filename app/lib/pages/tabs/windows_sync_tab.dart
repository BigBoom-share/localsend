import 'package:flutter/material.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/photo_archive_destination_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/native/pick_directory_path.dart';
import 'package:localsend_app/util/photo_archive_text.dart';
import 'package:localsend_app/util/ui/snackbar.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:refena_flutter/refena_flutter.dart';

class WindowsSyncTab extends StatefulWidget {
  const WindowsSyncTab({super.key});

  @override
  State<WindowsSyncTab> createState() => _WindowsSyncTabState();
}

class _WindowsSyncTabState extends State<WindowsSyncTab> {
  bool _updating = false;

  @override
  Widget build(BuildContext context) {
    final ref = context.ref;
    final destination = ref.watch(photoArchiveDestinationProvider);
    final alias = ref.watch(settingsProvider.select((settings) => settings.alias));
    final https = ref.watch(settingsProvider.select((settings) => settings.https));
    final listening = ref.watch(serverProvider.select((server) => server != null));

    return ResponsiveListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      children: [
        Text(photoArchiveText('Sync', '同步'), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 20),
        Text(photoArchiveText('Save to', '接收目录'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        SelectableText(destination?.path ?? photoArchiveText('Choose where to save photos and videos.', '选择同步照片和视频在电脑上的保存位置。')),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: _updating ? null : () => _updateDestination(pick: true),
              icon: const Icon(Icons.folder_open),
              label: Text(destination == null ? photoArchiveText('Choose folder', '选择文件夹') : photoArchiveText('Change folder', '更改文件夹')),
            ),
            if (destination != null)
              TextButton(
                onPressed: _updating ? null : () => _updateDestination(pick: false),
                child: Text(photoArchiveText('Clear destination', '清除目录')),
              ),
          ],
        ),
        if (destination != null) ...[
          const SizedBox(height: 24),
          Text(alias, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            !https
                ? photoArchiveText('Enable HTTPS in Settings to receive a sync request.', '请在设置中开启 HTTPS，以接收同步请求。')
                : !listening
                ? photoArchiveText('Receive is offline. Check the Receive tab.', '接收服务离线，请检查「接收」页面。')
                : photoArchiveText(
                    'Ready. Start sync on your phone, then confirm the request here.',
                    '等待手机发起同步。收到请求后，在电脑上点「同意并同步」。',
                  ),
          ),
        ],
      ],
    );
  }

  Future<void> _updateDestination({required bool pick}) async {
    if (_updating) {
      return;
    }
    final notifier = context.ref.notifier(photoArchiveDestinationProvider);
    setState(() => _updating = true);
    try {
      final directory = pick ? await pickDirectoryPath() : null;
      if (mounted && (!pick || directory != null)) {
        await notifier.setDestination(directory);
      }
    } catch (_) {
      if (mounted) {
        context.showSnackBar(photoArchiveText('Could not set the sync folder.', '无法设置接收目录。'));
      }
    } finally {
      if (mounted) {
        setState(() => _updating = false);
      }
    }
  }
}
