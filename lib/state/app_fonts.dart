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

enum AppFontPreset {
  defaultFont(null),
  serif('serif'),
  monospace('monospace');

  const AppFontPreset(this.family);
  final String? family;
}

enum AppFontFailure implements Exception {
  invalidFile,
  tooLarge,
  libraryFull,
  importFailed,
  unavailable,
  saveFailed,
}

typedef AppFontFile = ({
  String name,
  Future<int> Function() length,
  Stream<List<int>> Function() read,
});

typedef AppFontEntry = ({String id, String name});
typedef AppFontLibrary = ({
  String selected,
  String? family,
  List<AppFontEntry> fonts,
  Set<String> unavailable,

  /// How much the active face's words are grown to look the size the rest of
  /// the interface was drawn for. See [AppFontStore.setScale].
  double scale,
});
typedef AppFontImport = ({int added, List<AppFontFailure> failures});
typedef _SavedFonts = ({
  String selected,
  List<AppFontEntry> fonts,
  Map<String, double> scales,
});

/// Device-local font files and one active typeface. Only the active font is
/// loaded when an engine starts. Import never needs a server or the original
/// picker path after its bytes have been copied.
class AppFontStore extends ValueNotifier<AppFontLibrary> {
  factory AppFontStore.forPreferences(SharedPreferences preferences) =>
      _owners[preferences] ??= AppFontStore(preferences);

  AppFontStore(
    this._preferences, {
    Future<Directory> Function()? directory,
    Future<bool> Function(String id)? validate,
    Future<void> Function(Uint8List bytes, String family)? register,
  }) : _directory = directory ?? _appFontDirectory,
       _validate = validate ?? _validateOnAndroid,
       _register = register ?? _registerFont,
       super((
         selected: _default,
         family: null,
         fonts: const [],
         unavailable: const {},
         scale: 1,
       )) {
    _saved = _read();
    _publish();
    ready = _writes = _restore();
  }

  static final _owners = Expando<AppFontStore>();
  static const preferenceKey = 'oc.appFonts';
  static const legacyKey = 'oc.chatFont';
  static const maxFonts = 16;
  static const maxBytes = 32 * 1024 * 1024;
  static const extensions = ['ttf', 'otf', 'ttc'];
  static const _default = 'defaultFont';

  /// The range a face's words may be grown or shrunk. Faces differ in how
  /// large their glyphs are drawn inside the same em, and a face whose glyphs
  /// are small reads as "tiny text" at a size that suits the bundled one.
  static const minScale = 0.9;
  static const maxScale = 1.4;

  /// The steps the settings slider offers, as percentages.
  static const scalePercents = [90, 100, 110, 120, 130, 140];

  static const _empty = (
    selected: _default,
    fonts: <AppFontEntry>[],
    scales: <String, double>{},
  );
  static final _idPattern = RegExp(r'^[a-f0-9]{32}$');

  final SharedPreferences _preferences;
  final Future<Directory> Function() _directory;
  final Future<bool> Function(String) _validate;
  final Future<void> Function(Uint8List, String) _register;
  late final Future<void> ready;
  late Future<void> _writes;
  late _SavedFonts _saved;
  final _registered = <String>{};
  final _unavailable = <String>{};

  static String _family(String id) => 'ImportedAppFont_$id';

  static AppFontEntry? _entry(Object? data) {
    if (data is! Map<String, dynamic>) return null;
    final id = data['id'];
    final name = data['name'];
    return id is String &&
            _idPattern.hasMatch(id) &&
            name is String &&
            name.trim().isNotEmpty &&
            name.length <= 255
        ? (id: id, name: name)
        : null;
  }

  static Map<String, dynamic>? _object(Object? raw) {
    if (raw is! String || raw.length > 32768) return null;
    try {
      final data = jsonDecode(raw);
      return data is Map<String, dynamic> ? data : null;
    } on FormatException {
      return null;
    }
  }

  static AppFontPreset? _preset(Object? name) =>
      AppFontPreset.values.where((preset) => preset.name == name).firstOrNull;

  _SavedFonts _read() {
    final raw = _preferences.get(preferenceKey);
    if (raw == null) {
      // The previous release saved at most one font. Its ID still addresses
      // the same private file, even if a preset was selected at upgrade time.
      final old = _object(_preferences.get(legacyKey));
      final font = _entry(old);
      final mode = old?['mode'];
      return (
        selected: mode == 'custom' && font != null
            ? font.id
            : _preset(mode)?.name ?? _default,
        fonts: List.unmodifiable([?font]),
        scales: const <String, double>{},
      );
    }
    final data = _object(raw);
    if (data == null) return _empty;
    final seen = <String>{};
    final fonts = <AppFontEntry>[];
    if (data['fonts'] case final List<dynamic> records) {
      for (final record in records) {
        final font = _entry(record);
        if (font != null && seen.add(font.id)) fonts.add(font);
        if (fonts.length == maxFonts) break;
      }
    }
    final selected = data['selected'];
    return (
      selected:
          selected is String &&
              (_preset(selected) != null || seen.contains(selected))
          ? selected
          : _default,
      fonts: List.unmodifiable(fonts),
      scales: _scales(data['scales']),
    );
  }

  /// A saved scale per face id. Out-of-range and non-numeric entries are
  /// dropped rather than clamped: a corrupt value must not silently make
  /// every screen's words the wrong size.
  static Map<String, double> _scales(Object? raw) {
    if (raw is! Map) return const <String, double>{};
    final scales = <String, double>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || key.isEmpty || key.length > 64) continue;
      if (value is! num) continue;
      final scale = value.toDouble();
      if (scale < minScale || scale > maxScale) continue;
      scales[key] = scale;
    }
    return Map.unmodifiable(scales);
  }

  void _publish() {
    final selected = _saved.selected;
    final available =
        _registered.contains(selected) || _preset(selected) != null;
    value = (
      selected: selected,
      family: _registered.contains(selected)
          ? _family(selected)
          : _preset(selected)?.family,
      fonts: _saved.fonts,
      unavailable: Set.unmodifiable(_unavailable),
      // Compensation belongs to this face, not to the fallback shown while
      // its file is loading or unavailable. Keep its saved setting for retry.
      scale: available ? (_saved.scales[selected] ?? 1) : 1,
    );
  }

  Future<void> _restore() async {
    if (_preset(_saved.selected) != null) return;
    try {
      await _load(_saved.selected);
    } catch (_) {
      _unavailable.add(_saved.selected);
    }
    _publish();
  }

  Future<T> _enqueue<T>(Future<T> Function() write) {
    final next = _writes.then((_) => write());
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _save(_SavedFonts next) async {
    try {
      final saved = await _preferences.setString(
        preferenceKey,
        jsonEncode({
          'selected': next.selected,
          'fonts': [
            for (final f in next.fonts) {'id': f.id, 'name': f.name},
          ],
          'scales': next.scales,
        }),
      );
      if (!saved) throw AppFontFailure.saveFailed;
    } catch (_) {
      try {
        await _preferences.reload();
      } catch (_) {
        // Keep the acknowledged state instead of the optimistic cache value.
      }
      throw AppFontFailure.saveFailed;
    }
    _saved = (
      selected: next.selected,
      fonts: List.unmodifiable(next.fonts),
      scales: Map.unmodifiable(next.scales),
    );
  }

  Future<void> select(String choice) => _enqueue(() async {
    if (choice == _saved.selected && !_unavailable.contains(choice)) return;
    if (_preset(choice) == null) {
      if (!_saved.fonts.any((font) => font.id == choice)) {
        throw AppFontFailure.unavailable;
      }
      try {
        await _load(choice);
      } catch (_) {
        _unavailable.add(choice);
        _publish();
        throw AppFontFailure.unavailable;
      }
    }
    await _save((selected: choice, fonts: _saved.fonts, scales: _saved.scales));
    _unavailable.remove(choice);
    _publish();
  });

  /// Keep every valid file in the batch. Activate only the first successful
  /// one; keeping the rest off the engine saves memory on large font sets.
  Future<AppFontImport> importFonts(List<AppFontFile> files) =>
      _enqueue(() async {
        final added = <AppFontEntry>[];
        final failures = <AppFontFailure>[];
        for (final source in files) {
          if (_saved.fonts.length + added.length >= maxFonts) {
            failures.add(AppFontFailure.libraryFull);
            continue;
          }
          final id = const Uuid().v4().replaceAll('-', '');
          File? candidate;
          try {
            final (name, length) = await _sourceInfo(source);
            candidate = await _file(id);
            await _copy(source, candidate, length);
            final bytes = await _validatedBytes(candidate, id);
            if (added.isEmpty) await _register(bytes, _family(id));
            added.add((id: id, name: name));
          } on AppFontFailure catch (error) {
            if (candidate != null) await _deleteFile(candidate);
            failures.add(error);
          } catch (_) {
            if (candidate != null) await _deleteFile(candidate);
            failures.add(AppFontFailure.importFailed);
          }
        }
        if (added.isNotEmpty) {
          final active = added.first.id;
          try {
            await _save((
              selected: active,
              fonts: [..._saved.fonts, ...added],
              scales: _saved.scales,
            ));
          } catch (_) {
            for (final font in added) {
              await _delete(font.id);
            }
            rethrow;
          }
          _registered.add(active);
          _publish();
        }
        return (
          added: added.length,
          failures: List<AppFontFailure>.unmodifiable(failures),
        );
      });

  Future<void> remove(String id) => _enqueue(() async {
    final remaining = _saved.fonts.where((font) => font.id != id).toList();
    if (remaining.length == _saved.fonts.length) return;
    final scales = Map<String, double>.of(_saved.scales)..remove(id);
    await _save((
      selected: _saved.selected == id ? _default : _saved.selected,
      fonts: remaining,
      scales: scales,
    ));
    _unavailable.remove(id);
    _registered.remove(id);
    _publish();
    await _delete(id);
  });

  /// Grows or shrinks the words of [id] so a face drawn small inside its own
  /// em looks like the size the interface was designed around. Stored per
  /// face: switching back to a face keeps the size chosen for it.
  ///
  /// A value outside [minScale]..[maxScale] is refused, not clamped: a typo
  /// in a restored backup must not silently resize every screen.
  Future<void> setScale(String id, double scale) => _enqueue(() async {
    if (!scale.isFinite || scale < minScale || scale > maxScale) {
      throw AppFontFailure.invalidFile;
    }
    if (_preset(id) == null && !_saved.fonts.any((font) => font.id == id)) {
      throw AppFontFailure.unavailable;
    }
    final rounded = (scale * 100).round() / 100;
    if ((_saved.scales[id] ?? 1) == rounded) return;
    final scales = Map<String, double>.of(_saved.scales);
    if (rounded == 1) {
      scales.remove(id);
    } else {
      scales[id] = rounded;
    }
    await _save((
      selected: _saved.selected,
      fonts: _saved.fonts,
      scales: scales,
    ));
    _publish();
  });

  Future<(String, int)> _sourceInfo(AppFontFile source) async {
    final name = p.basename(source.name.replaceAll('\\', '/')).trim();
    final extension = p.extension(name).toLowerCase();
    if (name.length > 255 ||
        extension.isEmpty ||
        !extensions.contains(extension.substring(1))) {
      throw AppFontFailure.invalidFile;
    }
    final length = await source.length();
    if (length <= 0) throw AppFontFailure.invalidFile;
    if (length > maxBytes) throw AppFontFailure.tooLarge;
    return (name, length);
  }

  Future<void> _copy(AppFontFile source, File target, int length) async {
    await target.parent.create(recursive: true);
    final output = await target.open(mode: FileMode.writeOnly);
    try {
      var count = 0;
      await for (final chunk in source.read()) {
        count += chunk.length;
        if (count > maxBytes) throw AppFontFailure.tooLarge;
        await output.writeFrom(chunk);
      }
      if (count != length) throw AppFontFailure.invalidFile;
      await output.flush();
    } finally {
      await output.close();
    }
  }

  Future<File> _file(String id) async =>
      File(p.join((await _directory()).path, '$id.font'));

  Future<Uint8List> _validatedBytes(File file, String id) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw AppFontFailure.invalidFile;
    }
    final length = await file.length();
    if (length > maxBytes) throw AppFontFailure.tooLarge;
    final bytes = await file
        .openRead(0, length)
        .fold(BytesBuilder(copy: false), (buffer, chunk) => buffer..add(chunk));
    final data = bytes.takeBytes();
    if (!_hasFontTables(data) || !await _validate(id)) {
      throw AppFontFailure.invalidFile;
    }
    return data;
  }

  Future<void> _load(String id) async {
    if (_registered.contains(id)) return;
    await _register(await _validatedBytes(await _file(id), id), _family(id));
    _registered.add(id);
  }

  Future<void> _delete(String id) async {
    try {
      await _deleteFile(await _file(id));
    } catch (_) {
      // Not referenced any more; cleanup cannot undo a saved choice.
    }
  }

  static Future<void> _deleteFile(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // An absent or unreadable file does not change the saved library.
    }
  }
}

// Keep the directory of the previous release for in-place migration.
Future<Directory> _appFontDirectory() async => Directory(
  p.join((await getApplicationSupportDirectory()).path, 'chat_fonts'),
);

Future<void> _registerFont(Uint8List bytes, String family) =>
    ui.loadFontFromList(bytes, fontFamily: family);

// Flutter registration does not report a decode failure. Check the first
// face with Android's actual font parser before admitting it to the library.
Future<bool> _validateOnAndroid(String id) async =>
    !Platform.isAndroid ||
    (await const MethodChannel(
          'oc/chat_font',
        ).invokeMethod<bool>('validate', id) ??
        false);

/// A cheap SFNT bounds check before passing bytes to a renderer. A collection
/// contributes its first face, the one Flutter registers.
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
