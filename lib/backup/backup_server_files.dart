// Provider configuration and the keys behind it (provider-files, 2026-12-18):
// OpenCode reads `opencode.json` and its `{file:...}` key files from its own
// home inside the in-app server. None of that lives in SharedPreferences or
// Android's keystore, so a backup that only reads those stores silently misses
// every provider key a person added — including custom providers. This file
// names the files that may travel in a backup, and reads or writes them
// through the same bridge the provider editor uses.
//
// Reading goes through the bridge's `run`, whose answer keeps only the last
// 64 KB. Large files are therefore read in slices and every slice's length is
// checked, so a truncated answer fails instead of writing a corrupt key later.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../builtin/builtin_linux.dart';

/// The provider configurations the server reads, newest location first.
const serverProviderConfigPaths = <String>[
  '.oc-opencode2/config/opencode/opencode.json',
  '.oc-opencode2/config/opencode/opencode.jsonc',
  '.config/opencode/opencode.json',
  '.config/opencode/opencode.jsonc',
];

/// OpenCode's own sign-ins: tokens saved through `/connect`, which a provider
/// may rely on instead of a key file.
const serverAuthPaths = <String>[
  '.oc-opencode2/data/opencode/auth.json',
  '.local/share/opencode/auth.json',
];

/// Keys this app wrote for built-in and custom providers:
/// `/root/.secrets/opencode-plus/<provider>/<key>.key`.
final RegExp _managedKeyPath = RegExp(
  r'^\.secrets/opencode-plus/[a-zA-Z0-9._-]{1,48}/[a-zA-Z0-9_-]{1,48}\.key$',
);

/// Whether a file under the server's `/root` may be part of a backup. Anything
/// else stays out: the archive is not a copy of the whole server home.
bool isServerFileAllowed(String path) =>
    serverProviderConfigPaths.contains(path) ||
    serverAuthPaths.contains(path) ||
    _managedKeyPath.hasMatch(path);

/// The largest single file a backup will carry. Configs can list many models;
/// anything beyond this is refused instead of silently cut.
const maxServerFileBytes = 8 * 1024 * 1024;

class ServerFile {
  const ServerFile({required this.path, required this.bytes});

  /// Relative to the server home (`/root`).
  final String path;
  final Uint8List bytes;

  bool sameAs(ServerFile other) =>
      path == other.path && _bytesEqual(bytes, other.bytes);
}

/// A safely merged provider config. Only provider definitions are merged;
/// existing MCP, plugin and other local config is kept intact.
class ServerProviderConfigMerge {
  const ServerProviderConfigMerge({
    required this.bytes,
    required this.changed,
    required this.conflicts,
    required this.keptConflicts,
  });

  final Uint8List bytes;
  final bool changed;
  final int conflicts;
  final int keptConflicts;
}

/// Merge the incoming providers into the current server config. A provider ID
/// collision is the only provider-level conflict: by default the local
/// definition wins, or [useBackupForConflicts] selects the archived version.
/// All non-provider fields remain local-only and are never changed.
/// Returns null for JSONC or a malformed document, where a file-level choice is
/// safer than trying to edit a format we do not understand.
ServerProviderConfigMerge? mergeServerProviderConfig({
  required ServerFile current,
  required ServerFile backup,
  bool useBackupForConflicts = false,
}) {
  if (current.path != backup.path ||
      !serverProviderConfigPaths.contains(current.path)) {
    return null;
  }
  final Map<String, dynamic> local;
  final Map<String, dynamic> incoming;
  try {
    final localValue = jsonDecode(utf8.decode(current.bytes));
    final incomingValue = jsonDecode(utf8.decode(backup.bytes));
    if (localValue is! Map || incomingValue is! Map) return null;
    local = Map<String, dynamic>.from(localValue);
    incoming = Map<String, dynamic>.from(incomingValue);
  } on Object {
    return null;
  }

  // Missing provider fields mean an empty provider set, not an unsupported
  // document. Do not confuse that with an ambiguous or invalid field.
  for (final config in [local, incoming]) {
    if (config.containsKey('providers') && config.containsKey('provider')) {
      return null;
    }
  }
  final localProviderKey = _providerKey(local);
  final incomingProviderKey = _providerKey(incoming);
  if (localProviderKey != null &&
      incomingProviderKey != null &&
      localProviderKey != incomingProviderKey) {
    return null;
  }

  final localRaw = local[localProviderKey];
  final incomingRaw = incoming[incomingProviderKey];
  if ((localProviderKey != null && localRaw is! Map) ||
      (incomingProviderKey != null && incomingRaw is! Map)) {
    return null;
  }
  final localProviders = localRaw is Map
      ? Map<String, dynamic>.from(localRaw)
      : <String, dynamic>{};
  final incomingProviders = incomingRaw is Map
      ? Map<String, dynamic>.from(incomingRaw)
      : <String, dynamic>{};
  final providers = Map<String, dynamic>.from(localProviders);
  var conflicts = 0;
  var keptConflicts = 0;
  for (final entry in incomingProviders.entries) {
    if (!providers.containsKey(entry.key)) {
      providers[entry.key] = entry.value;
      continue;
    }
    if (_sameJsonValue(providers[entry.key], entry.value)) continue;
    conflicts++;
    if (useBackupForConflicts) {
      providers[entry.key] = entry.value;
    } else {
      keptConflicts++;
    }
  }

  final merged = Map<String, dynamic>.from(local);
  final providerKey = localProviderKey ?? incomingProviderKey;
  if (providerKey != null && providers.isNotEmpty) {
    merged[providerKey] = providers;
  }
  final changed = !_sameJsonValue(local, merged);
  return ServerProviderConfigMerge(
    bytes: changed
        ? Uint8List.fromList(
            utf8.encode(const JsonEncoder.withIndent('  ').convert(merged)),
          )
        : current.bytes,
    changed: changed,
    conflicts: conflicts,
    keptConflicts: keptConflicts,
  );
}

/// Whether a whole-file conflict needs a choice. New provider IDs in an
/// existing config can merge automatically; conflicting definitions still
/// use the per-file choice shown by the restore page.
bool serverFileHasConflict(ServerFile current, ServerFile backup) {
  if (current.sameAs(backup)) return false;
  final providerMerge = mergeServerProviderConfig(
    current: current,
    backup: backup,
  );
  return providerMerge == null || providerMerge.conflicts > 0;
}

String? _providerKey(Map<String, dynamic> config) {
  if (config.containsKey('providers')) return 'providers';
  if (config.containsKey('provider')) return 'provider';
  return null;
}

bool _sameJsonValue(Object? left, Object? right) {
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    for (final key in left.keys) {
      if (!right.containsKey(key) || !_sameJsonValue(left[key], right[key])) {
        return false;
      }
    }
    return true;
  }
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!_sameJsonValue(left[index], right[index])) return false;
    }
    return true;
  }
  return left == right;
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

/// One JSON object holds them all. Base64 keeps bytes exact and lets one
/// checksum-able file describe what the archive carries.
const serverFilesFormat = 'opencode-plus-server-files';
const serverFilesFormatVersion = 1;

String encodeServerFiles(List<ServerFile> files) =>
    const JsonEncoder.withIndent('  ').convert({
      'format': serverFilesFormat,
      'formatVersion': serverFilesFormatVersion,
      'files': [
        for (final file in files)
          {'path': file.path, 'base64': base64Encode(file.bytes)},
      ],
    });

/// Reads the archive's server-file document. A path outside the allowlist or a
/// body that is not base64 makes the archive damaged, not silently partial.
List<ServerFile> decodeServerFiles(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    throw const FormatException('server files: not JSON');
  }
  if (decoded is! Map ||
      decoded['format'] != serverFilesFormat ||
      decoded['formatVersion'] != serverFilesFormatVersion ||
      decoded['files'] is! List) {
    throw const FormatException('server files: not this format');
  }
  final files = <ServerFile>[];
  final seen = <String>{};
  for (final item in decoded['files'] as List) {
    if (item is! Map || item['path'] is! String || item['base64'] is! String) {
      throw const FormatException('server files: invalid entry');
    }
    final path = item['path'] as String;
    if (!isServerFileAllowed(path) || !seen.add(path)) {
      throw const FormatException('server files: path not allowed');
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(item['base64'] as String);
    } on FormatException {
      throw const FormatException('server files: invalid base64');
    }
    if (bytes.length > maxServerFileBytes) {
      throw const FormatException('server files: file too large');
    }
    files.add(ServerFile(path: path, bytes: bytes));
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return files;
}

/// Why server files cannot be read or written here.
class ServerFilesUnavailable implements Exception {
  const ServerFilesUnavailable();
}

/// A file the bridge would not carry whole.
class ServerFileTruncated implements Exception {
  const ServerFileTruncated(this.path);

  final String path;

  @override
  String toString() => 'ServerFileTruncated($path)';
}

/// The bridge the backup uses. A test supplies a fake; the app supplies
/// [BuiltinServerFiles].
abstract interface class ServerFileGateway {
  /// False when no in-app Ubuntu is installed: there is nothing to read, and
  /// nothing can be written back.
  Future<bool> get available;

  /// Every allowed file that exists, or only [paths] when given.
  Future<List<ServerFile>> read([Iterable<String>? paths]);

  /// Writes the files, creating their folders. Refuses paths outside the
  /// allowlist.
  Future<void> write(List<ServerFile> files);
}

/// Reads and writes those files inside the in-app server.
class BuiltinServerFiles implements ServerFileGateway {
  BuiltinServerFiles({BuiltinLinux? linux}) : _linux = linux ?? BuiltinLinux();

  final BuiltinLinux _linux;

  /// One bridge answer loses everything but the last 64 KB; a slice is small
  /// enough that its base64 body and the size line fit together.
  static const _sliceBytes = 32 * 1024;

  /// Above this, base64 of one answer could reach the 64 KB cap with a size
  /// line; the file is then read in slices.
  static const _singleReadBytes = 40 * 1024;

  @override
  Future<bool> get available async {
    if (!BuiltinLinux.supported) return false;
    try {
      return (await _linux.status()).installed;
    } on BuiltinLinuxException catch (error) {
      // Only a build without the bridge answers "no files"; a real failure to
      // ask must be reported, not mistaken for an empty server.
      if (error.code == 'unsupported_platform' ||
          error.code == 'missing_plugin') {
        return false;
      }
      rethrow;
    }
  }

  static const _listScript = r'''
set -u
root=/root
for p in \
  "$root/.oc-opencode2/config/opencode/opencode.json" \
  "$root/.oc-opencode2/config/opencode/opencode.jsonc" \
  "$root/.config/opencode/opencode.json" \
  "$root/.config/opencode/opencode.jsonc" \
  "$root/.oc-opencode2/data/opencode/auth.json" \
  "$root/.local/share/opencode/auth.json"; do
  [ -f "$p" ] && printf '%s\n' "${p#$root/}"
done
for f in "$root"/.secrets/opencode-plus/*/*.key; do
  [ -f "$f" ] && printf '%s\n' "${f#$root/}"
done
exit 0
''';

  static String _quote(String path) => "'${path.replaceAll("'", "'\\''")}'";

  @override
  Future<List<ServerFile>> read([Iterable<String>? paths]) async {
    if (!await available) throw const ServerFilesUnavailable();
    final names = paths == null ? await _list() : [...paths];
    final files = <ServerFile>[];
    for (final path in names) {
      if (!isServerFileAllowed(path)) continue;
      final bytes = await _readOne(path);
      if (bytes != null) files.add(ServerFile(path: path, bytes: bytes));
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  Future<List<String>> _list() async {
    final result = await _linux.run(
      _listScript,
      timeout: const Duration(seconds: 60),
    );
    if (result.exitCode != 0) throw const ServerFilesUnavailable();
    return [
      for (final line in const LineSplitter().convert(result.output))
        if (isServerFileAllowed(line.trim())) line.trim(),
    ];
  }

  Future<Uint8List?> _readOne(String path) async {
    final quoted = _quote(path);
    final head = await _linux.run(
      'set -u\n'
      'f=$quoted\n'
      '[ -f "\$f" ] || { printf "MISSING\\n"; exit 0; }\n'
      's=\$(stat -c %s "\$f") || exit 3\n'
      'printf "SIZE:%s\\n" "\$s"\n'
      'if [ "\$s" -le $_singleReadBytes ]; then base64 "\$f"; fi\n',
      timeout: const Duration(seconds: 60),
    );
    if (head.exitCode != 0) throw ServerFileTruncated(path);
    final output = head.output;
    if (output.startsWith('MISSING')) return null;
    final newline = output.indexOf('\n');
    if (newline < 0 || !output.startsWith('SIZE:')) {
      throw ServerFileTruncated(path);
    }
    final size = int.tryParse(output.substring(5, newline).trim());
    if (size == null || size < 0 || size > maxServerFileBytes) {
      throw ServerFileTruncated(path);
    }
    if (size <= _singleReadBytes) {
      final body = base64Decode(
        output.substring(newline + 1).replaceAll(RegExp(r'\s'), ''),
      );
      if (body.length != size) throw ServerFileTruncated(path);
      return body;
    }
    return _readSlices(path, size);
  }

  Future<Uint8List> _readSlices(String path, int size) async {
    final quoted = _quote(path);
    final builder = BytesBuilder(copy: false);
    for (var offset = 0; offset < size; offset += _sliceBytes) {
      final count = math.min(_sliceBytes, size - offset);
      final result = await _linux.run(
        'set -u\n'
        'f=$quoted\n'
        'tail -c +${offset + 1} "\$f" | head -c $count | base64\n',
        timeout: const Duration(seconds: 60),
      );
      if (result.exitCode != 0) throw ServerFileTruncated(path);
      final bytes = base64Decode(result.output.replaceAll(RegExp(r'\s'), ''));
      if (bytes.length != count) throw ServerFileTruncated(path);
      builder.add(bytes);
    }
    final bytes = builder.takeBytes();
    if (bytes.length != size) throw ServerFileTruncated(path);
    return bytes;
  }

  @override
  Future<void> write(List<ServerFile> files) async {
    if (!await available) throw const ServerFilesUnavailable();
    for (final file in files) {
      if (!isServerFileAllowed(file.path)) {
        throw const FormatException('server files: path not allowed');
      }
      await _linux.writeServerFile(
        relativePath: file.path,
        content: utf8.decode(file.bytes),
      );
    }
  }
}
