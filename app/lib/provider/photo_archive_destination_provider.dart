import 'dart:io';

import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

final photoArchiveDestinationProvider = NotifierProvider<PhotoArchiveDestinationNotifier, ({String path, String id})?>(
  (ref) => PhotoArchiveDestinationNotifier(ref.read(persistenceProvider)),
);

class PhotoArchiveDestinationNotifier extends Notifier<({String path, String id})?> {
  final PersistenceService _persistence;

  PhotoArchiveDestinationNotifier(this._persistence);

  @override
  ({String path, String id})? init() => _persistence.getPhotoArchiveDestination();

  Future<void> setDestination(String? directory) async {
    final resolved = directory == null ? null : await Directory(directory).resolveSymbolicLinks();
    await _persistence.setPhotoArchiveDestination(resolved);
    state = _persistence.getPhotoArchiveDestination();
  }
}
