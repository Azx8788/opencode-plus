import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

enum ChatFontMode { defaultFont, serif, monospace, custom }

enum ChatFontFailure implements Exception { invalidFile, tooLarge, saveFailed }

typedef ChatFontFile = ({
  String name,
  Future<int> Function() length,
  Stream<List<int>> Function() read,
});

typedef ChatFontSelection = ({
  ChatFontMode mode,
  String? family,
  String? customName,
  bool customUnavailable,
});

typedef _ImportedFont = ({String id, String name});
typedef _SavedFont = ({ChatFontMode mode, _ImportedFont? imported});

/// One font choice per device, not per server. The picker grants access only
/// long enough to copy the file. Preferences refer to an app-owned ID, never
/// to the picker path or a user-supplied filename.
class ChatFontStore extends ValueNotifier<ChatFontSelection> {
  factory ChatFontStore.forPreferences(SharedPreferences preferences) =>
      _owners[preferences] ??= ChatFontStore(preferences);

  ChatFontStore(
    this._preferences, {
    Future<Directory> Function()? directory,
    Future<bool> Function(String id)? validate,
    Future<void> Function(Uint8List bytes, String family)? register,
  }) : _directory = directory ?? _chatFontDirectory,
       _validate = validate ?? _validateOnAndroid,
       _register = register ?? _registerFont,
       super((
         mode: ChatFontMode.defaultFont,
         family: null,
         customName: null,
         customUnavailable: false,
       )) {
    _saved = _read();
    _publish();
    ready = _writes = _restore();
  }

  static final _owners = Expando<ChatFontStore>();
  static const preferenceKey = 'oc.chatFont';
  static const maxBytes = 32 * 1024 * 1024;
  static const _extensions = {'.ttf', '.otf', '.ttc'};
  static final _idPattern = RegExp(r'^[a-f0-9]{32}$');

  final SharedPreferences _preferences;
  final Future<Directory> Function() _directory;
  final Future<bool> Function(String) _validate;
  final Future<void> Function(Uint8List, String) _register;
  late final Future<void> ready;
  late Future<void> _writes;
  late _SavedFont _saved;
  String? _registeredId;
  bool _unavailable = false;

  static String _family(String id) => 'ImportedChatFont_$id';

  _SavedFont _read() {
    final raw = _preferences.get(preferenceKey);
    if (raw is String) {
      try {
        final data = jsonDecode(raw);
        if (data is Map<String, dynamic>) {
          final id = data['id'];
          final name = data['name'];
          final imported =
              id is String &&
                  _idPattern.hasMatch(id) &&
                  name is String &&
                  name.isNotEmpty &&
                  name.length <= 255
              ? (id: id, name: name)
              : null;
          final mode = ChatFontMode.values
              .where((mode) => mode.name == data['mode'])
              .firstOrNull;
          return (
            mode:
                mode == null ||
                    (mode == ChatFontMode.custom && imported == null)
                ? ChatFontMode.defaultFont
                : mode,
            imported: imported,
          );
        }
      } on FormatException {
        // Malformed preferences are equivalent to no choice.
      }
    }
    return (mode: ChatFontMode.defaultFont, imported: null);
  }

  void _publish() {
    final imported = _saved.imported;
    value = (
      mode: _saved.mode,
      family: switch (_saved.mode) {
        ChatFontMode.defaultFont => null,
        ChatFontMode.serif => 'serif',
        ChatFontMode.monospace => 'monospace',
        ChatFontMode.custom =>
          imported != null && _registeredId == imported.id
              ? _family(imported.id)
              : null,
      },
      customName: imported?.name,
      customUnavailable: _unavailable,
    );
  }

  Future<void> _restore() async {
    final imported = _saved.imported;
    if (_saved.mode == ChatFontMode.custom && imported != null) {
      try {
        await _load(await _file(imported.id), imported.id);
        _registeredId = imported.id;
      } catch (_) {
        // A missing or unreadable copy must never stop the app from opening.
        _unavailable = true;
      }
      _publish();
    }
  }

  Future<void> _enqueue(Future<void> Function() write) {
    final next = _writes.then((_) => write());
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _save(_SavedFont next) async {
    final imported = next.imported;
    try {
      final saved = await _preferences.setString(
        preferenceKey,
        jsonEncode({
          'mode': next.mode.name,
          if (imported != null) 'id': imported.id,
          if (imported != null) 'name': imported.name,
        }),
      );
      if (!saved) throw ChatFontFailure.saveFailed;
    } catch (_) {
      try {
        await _preferences.reload();
      } catch (_) {
        // Keep the last acknowledged choice, not the optimistic cache.
      }
      throw ChatFontFailure.saveFailed;
    }
    _saved = next;
  }

  Future<void> select(ChatFontMode mode) => _enqueue(() async {
    final imported = _saved.imported;
    if (mode == _saved.mode && (mode != ChatFontMode.custom || !_unavailable)) {
      return;
    }
    if (mode == ChatFontMode.custom) {
      if (imported == null) throw ChatFontFailure.invalidFile;
      if (_registeredId != imported.id) {
        try {
          await _load(await _file(imported.id), imported.id);
        } catch (_) {
          _unavailable = true;
          _publish();
          rethrow;
        }
      }
    }
    await _save((mode: mode, imported: imported));
    if (mode == ChatFontMode.custom) {
      _registeredId = imported!.id;
      _unavailable = false;
    }
    _publish();
  });

  Future<void> importFont(ChatFontFile source) => _enqueue(() async {
    final name = p.basename(source.name.replaceAll('\\', '/')).trim();
    if (name.length > 255 ||
        !_extensions.contains(p.extension(name).toLowerCase())) {
      throw ChatFontFailure.invalidFile;
    }
    final length = await source.length();
    if (length <= 0) throw ChatFontFailure.invalidFile;
    if (length > maxBytes) throw ChatFontFailure.tooLarge;

    final before = _saved.imported;
    // Engine font aliases are not unloadable. A new ID ensures replacement
    // never resolves to a previously registered face with the same filename.
    final id = const Uuid().v4().replaceAll('-', '');
    final candidate = await _file(id);
    try {
      await candidate.parent.create(recursive: true);
      final output = await candidate.open(mode: FileMode.writeOnly);
      try {
        var count = 0;
        await for (final chunk in source.read()) {
          count += chunk.length;
          if (count > maxBytes) throw ChatFontFailure.tooLarge;
          await output.writeFrom(chunk);
        }
        if (count != length) throw ChatFontFailure.invalidFile;
        await output.flush();
      } finally {
        await output.close();
      }
      await _load(candidate, id);
      await _save((mode: ChatFontMode.custom, imported: (id: id, name: name)));
    } catch (_) {
      await _delete(id);
      rethrow;
    }
    _registeredId = id;
    _unavailable = false;
    _publish();
    if (before != null) await _delete(before.id);
  });

  Future<void> removeCustom() => _enqueue(() async {
    final before = _saved.imported;
    if (before == null) return;
    await _save((
      mode: _saved.mode == ChatFontMode.custom
          ? ChatFontMode.defaultFont
          : _saved.mode,
      imported: null,
    ));
    _registeredId = null;
    _unavailable = false;
    _publish();
    await _delete(before.id);
  });

  Future<File> _file(String id) async =>
      File(p.join((await _directory()).path, '$id.font'));

  Future<void> _load(File file, String id) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw ChatFontFailure.invalidFile;
    }
    final length = await file.length();
    if (length > maxBytes) throw ChatFontFailure.tooLarge;
    // A bounded read even if the file changes after the length check.
    final bytes = await file
        .openRead(0, length)
        .fold(BytesBuilder(copy: false), (buffer, chunk) => buffer..add(chunk));
    final data = bytes.takeBytes();
    if (!_hasFontTables(data) || !await _validate(id)) {
      throw ChatFontFailure.invalidFile;
    }
    await _register(data, _family(id));
  }

  Future<void> _delete(String id) async {
    try {
      await (await _file(id)).delete();
    } catch (_) {
      // The font is no longer referenced. Cleanup cannot undo a saved choice.
    }
  }
}

Future<Directory> _chatFontDirectory() async => Directory(
  p.join((await getApplicationSupportDirectory()).path, 'chat_fonts'),
);

Future<void> _registerFont(Uint8List bytes, String family) =>
    ui.loadFontFromList(bytes, fontFamily: family);

// Flutter's font loader does not surface a decode failure, so ask Android's
// font parser to accept the first face before publishing the new family.
Future<bool> _validateOnAndroid(String id) async =>
    !Platform.isAndroid ||
    (await const MethodChannel(
          'oc/chat_font',
        ).invokeMethod<bool>('validate', id) ??
        false);

/// A cheap SFNT bounds check before passing local bytes to either renderer.
/// A collection contributes its first face, the one Flutter will register.
bool _hasFontTables(Uint8List bytes) {
  final length = bytes.length;
  if (length < 12) return false;
  final data = ByteData.sublistView(bytes);
  var face = 0;
  if (data.getUint32(0) == 0x74746366) {
    // ttcf
    final count = data.getUint32(8);
    if (count == 0 || count > (length - 12) ~/ 4) return false;
    face = data.getUint32(12);
    if (face < 12 + count * 4 || face > length - 12) return false;
  }
  if (!const {
    0x00010000,
    0x4f54544f,
    0x74727565,
  }.contains(data.getUint32(face))) {
    return false;
  }
  final tables = data.getUint16(face + 4);
  final start = face + 12;
  if (tables > (length - start) ~/ 16) return false;
  var head = false, cmap = false, maxp = false;
  for (var i = 0; i < tables; i++) {
    final entry = start + 16 * i;
    final offset = data.getUint32(entry + 8);
    final size = data.getUint32(entry + 12);
    if (offset > length || size > length - offset) return false;
    switch (data.getUint32(entry)) {
      case 0x68656164: // head
        head = size >= 54 && data.getUint32(offset + 12) == 0x5f0f3cf5;
      case 0x636d6170: // cmap
        cmap = size >= 4;
      case 0x6d617870: // maxp
        maxp = size >= 6;
    }
  }
  return head && cmap && maxp;
}
