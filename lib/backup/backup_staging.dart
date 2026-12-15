import 'dart:io';

import 'package:path_provider/path_provider.dart';

final backupStaging = BackupStaging();

/// Export sources must be regular files inside Android's filesDir. The SAF
/// provider reserves this directory because a job may hold plain-text keys.
class BackupStaging {
  static const _folder = '.oc-backup-staging';
  static const _prefix = 'export-';

  // Start once on launch. A first export racing startup joins the same sweep
  // before creating its directory, so the sweep never removes a live job.
  late final Future<void> cleanup = _removeAbandoned();

  Future<Directory> _root() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/$_folder');
  }

  Future<Directory> create() async {
    await cleanup;
    final root = await _root();
    await root.create();
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid backup staging directory');
    }
    return root.createTemp(_prefix);
  }

  Future<void> _removeAbandoned() async {
    try {
      final root = await _root();
      if (await FileSystemEntity.type(root.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return;
      }
      await for (final child in root.list(followLinks: false)) {
        if (child is Directory &&
            child.path.startsWith('${root.path}/$_prefix')) {
          await discardBackupStaging(child);
        }
      }
    } on Exception {
      // Storage may be unavailable during launch. Retry on the next launch.
    }
  }
}

Future<void> discardBackupStaging(Directory directory) async {
  try {
    await directory.delete(recursive: true);
  } on FileSystemException {
    // A failed cleanup is retried by the next startup sweep.
  }
}
