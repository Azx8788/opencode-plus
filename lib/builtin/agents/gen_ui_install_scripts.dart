import 'dart:convert';

import '../../domain/agent_catalog.dart';
import '../../domain/genui/gen_ui_status.dart';
import 'gen_ui_server.dart';
import 'paseo_scripts.dart';

/// App-authored script; no agent-supplied strings participate in construction.
/// Guest root ownership is checked for OpenCode as an installer guard,
/// not isolation: in-app Ubuntu is one owner-approved trust zone.
String genUiInstallScript({
  required String profileId,
  required GenUiAgent agent,
  required bool enabled,
}) => _genUiManagedScript(profileId: profileId, agent: agent, enabled: enabled);

String genUiVerificationScript({
  required String profileId,
  required GenUiAgent agent,
}) => _genUiManagedScript(
  profileId: profileId,
  agent: agent,
  enabled: true,
  verify: true,
);

String _genUiManagedScript({
  required String profileId,
  required GenUiAgent agent,
  required bool enabled,
  bool verify = false,
}) {
  if (!RegExp(r'^[a-zA-Z0-9_-]{1,96}$').hasMatch(profileId)) {
    throw ArgumentError('Invalid managed profile identity');
  }
  final format = agent.config;
  if (format == null) {
    throw ArgumentError('${agent.id} has no MCP registration yet');
  }
  // The installer's writers are keyed by config format, not by agent.
  final agentUser = format == McpConfigFormat.codexCli;
  if (agentUser != (agent.runsAs == AgentRunUser.agentUser)) {
    throw ArgumentError('${agent.id}: format and run user disagree');
  }
  final codexVersion = AgentCatalog.builtIn.byId('codex')!.recipe!.version;
  final home = '/home/oc/.oc-profiles/$profileId';
  final directory = agentUser ? '$home/.oc-genui' : '/root/.oc-genui/${agent.id}';
  final config = switch (format) {
    McpConfigFormat.codexCli => '$home/codex/config.toml',
    McpConfigFormat.openCodeV2 =>
      '/root/.oc-opencode2/config/opencode/opencode.json',
  };
  final kind = switch (format) {
    McpConfigFormat.codexCli => 'codex',
    McpConfigFormat.openCodeV2 => 'openCode2',
  };
  final data = base64.encode(
    utf8.encode(
      jsonEncode({
        'profile': profileId,
        'kind': kind,
        'enable': enabled,
        'verify': verify,
        'codexVersion': codexVersion,
        'nodeVersion': PaseoPhoneScripts.nodeVersion,
        // Transport qualification is version-specific, not inherited by a
        // future catalog update. Refresh these only with new runtime evidence.
        'qualifiedPins': false,
        'home': home,
        'directory': directory,
        'config': config,
        'cli': '/home/oc/.local/share/oc-agents/codex/$codexVersion/launch',
        'node': agentUser ? '/home/oc/.local/node/bin/node' : '/usr/bin/node',
        'helper': genUiServerScript(enabledMarkerPath: '$directory/enabled'),
      }),
    ),
  );
  return '''
set -eu
umask 077
# Python is a system executable, never the agent-owned Node runtime.
[ -x /usr/bin/python3 ] || exit 20
/usr/bin/python3 - '$data' <<'OC_GENUI_SETUP' 2>/dev/null
$_installer
OC_GENUI_SETUP
''';
}

const _installer = r'''
import os, sys, json, stat, base64, pathlib, tempfile, hashlib, fcntl, subprocess
class SetupError(Exception):
    def __init__(self, code): self.code = code

def fail(code): raise SetupError(code)

def safe(path, directory=False, create=False):
    path = pathlib.Path(path)
    for part in [*reversed(path.parents), path]:
        try: info = os.lstat(part)
        except FileNotFoundError:
            if create:
                os.mkdir(part, 0o700)
                info = os.lstat(part)
            else:
                return False
        if stat.S_ISLNK(info.st_mode): fail(22)
        if part != path or directory:
            if not stat.S_ISDIR(info.st_mode): fail(22)
        elif not stat.S_ISREG(info.st_mode): fail(22)
    return True

def read(path, maximum=1048576):
    if not safe(path): return None
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, 'rb') as stream:
        value = stream.read(maximum + 1)
    if len(value) > maximum: fail(21)
    return value

def read_json(path):
    raw = read(path)
    if raw is None: return {}
    try: value = json.loads(raw)
    except Exception: fail(21)
    if not isinstance(value, dict): fail(21)
    return value

def atomic(path, value):
    safe(path)
    parent = str(pathlib.Path(path).parent)
    safe(parent, directory=True)
    fd, temporary = tempfile.mkstemp(prefix='.oc-ui-', dir=parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(value)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, 0o600)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary): os.unlink(temporary)

def save_json(path, value):
    atomic(path, (json.dumps(value, separators=(',', ':')) + '\n').encode())

def remove(path):
    if safe(path): os.unlink(path)

def run_cli(args, environment, capture=False):
    if not safe(args[0]) or not os.access(args[0], os.X_OK):
        return (False, b'') if capture else False
    try:
        result = subprocess.run(args, env=environment, stdin=subprocess.DEVNULL,
          stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
          stderr=subprocess.DEVNULL, timeout=30)
    except Exception:
        return (False, b'') if capture else False
    if capture:
        return result.returncode == 0, result.stdout if len(result.stdout) <= 65536 else b''
    return result.returncode == 0

def codex_env(d, config_parent):
    return dict(os.environ, HOME=d['home'], CODEX_HOME=config_parent)

def codex_expected(d, helper):
    return {'type': 'stdio', 'command': d['node'], 'args': [helper]}

def codex_get(d, environment):
    ok, output = run_cli([d['cli'], 'mcp', 'get', '--json', 'oc-ui'], environment, capture=True)
    if not ok: return None
    try: value = json.loads(output)
    except Exception: fail(21)
    transport = value.get('transport') if isinstance(value, dict) else None
    if not isinstance(transport, dict): fail(21)
    command = transport.get('command')
    args = transport.get('args')
    if not isinstance(command, str) or not isinstance(args, list) or any(not isinstance(x, str) for x in args):
        fail(21)
    return {'type': 'stdio', 'command': command, 'args': args}

def codex_mutate(d, environment, args):
    return run_cli([d['cli'], 'mcp'] + args, environment)

def verify_codex(d, helper, config_parent, environment):
    if not safe(d['cli']) or not os.access(d['cli'], os.X_OK): fail(20)
    if not safe(d['node']) or not os.access(d['node'], os.X_OK): fail(20)
    ok, output = run_cli([d['cli'], '--version'], environment, capture=True)
    if not ok or d['codexVersion'].encode() not in output: fail(24)
    ok, output = run_cli([d['node'], '--version'], environment, capture=True)
    if not ok or output.decode('utf-8', 'replace').strip() != d['nodeVersion']: fail(24)
    if codex_get(d, environment) != codex_expected(d, helper): fail(24)

def slot(config, create=False):
    if 'mcp' not in config:
        if not create: return {}
        config['mcp'] = {}
    result = config['mcp']
    if not isinstance(result, dict): fail(21)
    if 'servers' not in result:
        if not create: return {}
        result['servers'] = {}
    result = result['servers']
    if not isinstance(result, dict): fail(21)
    return result

def root_owned(path):
    # Check existing ancestors before creating anything below them. Together
    # with safe() this refuses symlinks, foreign owners and writable ancestors.
    # Guest metadata remains a precondition, not a confinement qualification.
    path = pathlib.Path(path)
    for part in [*reversed(path.parents), path]:
        try: info = os.stat(part, follow_symlinks=False)
        except FileNotFoundError: return
        if stat.S_ISLNK(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022: fail(22)

def root_executable(path):
    if not safe(path): fail(20)
    root_owned(path)
    if not os.access(path, os.X_OK): fail(20)

def root_node(manifest, helper):
    if manifest:
        entry = manifest.get('entry')
        command = entry.get('command') if isinstance(entry, dict) else None
        if (not isinstance(command, list) or len(command) != 2
          or command[0] not in ROOT_NODES or command[1] != helper): fail(21)
        # Keep the owned argv stable when candidates appear/disappear. Disable
        # must still remove this entry even if its runtime was uninstalled.
        return command[0]
    for candidate in ROOT_NODES:
        if not safe(candidate): continue
        root_executable(candidate)
        return candidate
    fail(20)

# Fixed app-owned candidate paths: the built-in setup installs the first;
# distro-based installations may already provide the second. Never search
# PATH or follow /usr/local/bin/node into agent-controlled locations.
ROOT_NODES = ('/opt/node/bin/node', '/usr/bin/node')

def main():
    d = json.loads(base64.b64decode(sys.argv[1]))
    kind, owner = d['kind'], d['profile']
    agent_user = kind == 'codex'
    if kind not in ('codex', 'openCode2'): fail(22)
    if os.getuid() != (1000 if agent_user else 0): fail(22)
    if d['verify'] and not agent_user: fail(24)
    directory, config_path = d['directory'], d['config']
    if not d['enable'] and not safe(directory, directory=True): sys.exit(11)
    if not agent_user: root_owned(directory)
    if not safe(directory, directory=True, create=not d['verify']): fail(20)
    lock_path = directory + '/lock'
    if not agent_user: root_owned(lock_path)
    safe(lock_path)
    lock = os.open(lock_path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError: fail(23)
    marker, helper = directory + '/enabled', directory + '/server.cjs'
    manifest_path = directory + '/owners.json'
    for path in [marker, helper, manifest_path]:
        if not agent_user: root_owned(path)
        safe(path)
    manifest = read_json(manifest_path)
    if not d['enable'] and not manifest: sys.exit(11)
    config_parent = str(pathlib.Path(config_path).parent)
    if not agent_user: root_owned(config_path)
    if not safe(config_parent, directory=True, create=not d['verify']): fail(20)
    if agent_user:
        environment = codex_env(d, config_parent)
        if os.path.lexists(config_path) and not safe(config_path): fail(22)
        existing = codex_get(d, environment) if os.path.lexists(config_path) else None
    else:
        if os.path.lexists(config_path + 'c'):
            # Do not overwrite a user-managed config overlay.
            fail(21)
        current = read_json(config_path)
        existing = slot(current).get('oc-ui')
    owned = bool(manifest)
    if not agent_user: d['node'] = root_node(manifest, helper)
    expected = (codex_expected(d, helper) if agent_user else
      {'type':'local','command':[d['node'], helper],'disabled':False,'codemode':False})
    helper_bytes = d['helper'].encode()
    if owned:
        keys = set(manifest)
        # Older Claude manifests may still carry showPermissionAdded; it is
        # inert after Claude was removed and is dropped on the next write.
        allowed = ({'v','owners','entry','digest'},
          {'v','owners','entry','digest','showPermissionAdded'})
        if (keys not in allowed
          or manifest['v'] != 1
          or ('showPermissionAdded' in manifest and not isinstance(manifest['showPermissionAdded'], bool))
          or not isinstance(manifest['owners'], list)
          or any(not isinstance(x, str) for x in manifest['owners'])
          or manifest['entry'] != expected): fail(21)
        if existing is not None and existing != expected: fail(21)
    else:
        # A pre-manifest interruption in an older installer can leave only
        # our exact current helper. Recover that narrow case; never adopt an
        # unknown executable, preexisting registration, or enabled marker.
        orphan = read(helper)
        if (existing is not None or read(marker) is not None
          or (orphan is not None and orphan != helper_bytes)): fail(21)
    owners = set(manifest.get('owners', []))
    if d['verify']:
        if (not owned or owner not in owners or existing != expected
          or read(marker) != b'enabled\n'
          or manifest['digest'] != hashlib.sha256(helper_bytes).hexdigest()
          or read(helper) != helper_bytes): fail(24)
        if agent_user: verify_codex(d, helper, config_parent, environment)
        sys.exit(0)
    if not d['enable']:
        if not owned: sys.exit(11)
        owners.discard(owner)
        if owners:
            manifest['owners'] = sorted(owners)
            manifest.pop('showPermissionAdded', None)
            save_json(manifest_path, manifest)
            sys.exit(10)
        # Operational off is first, before CLI/config removal. Existing helper
        # processes then reject new calls even if the catalog remains loaded.
        remove(marker)
        if agent_user:
            if existing is not None and not codex_mutate(d, environment, ['remove', 'oc-ui']): fail(24)
            if codex_get(d, environment) is not None: fail(24)
        else:
            slot(current, True).pop('oc-ui', None)
            save_json(config_path, current)
        # Keep the inert script while already loaded clients may still refer
        # to it; profile deletion removes the private directory afterwards.
        manifest['owners'] = []
        manifest.pop('showPermissionAdded', None)
        save_json(manifest_path, manifest)
        sys.exit(10)
    if agent_user:
        if not safe(d['cli']) or not os.access(d['cli'], os.X_OK): fail(20)
        if not safe(d['node']) or not os.access(d['node'], os.X_OK): fail(20)
    else:
        root_executable(d['node'])
    new_manifest = {'v':1,'owners':sorted(owners | {owner}),
      'entry':expected,'digest':hashlib.sha256(helper_bytes).hexdigest()}
    old_manifest = read(manifest_path)
    old_helper = read(helper)
    old_marker = read(marker)
    if (owned and existing == expected and old_helper == helper_bytes
      and manifest == new_manifest and old_marker == b'enabled\n'):
        # Already installed. The caller still runs the independent readiness
        # verifier, without interrupting live helpers or rewriting files.
        sys.exit(0)
    codex_added = False
    rollback_marker = old_marker if (owned and old_helper is not None
      and hashlib.sha256(old_helper).hexdigest() == manifest['digest']
      and old_marker == b'enabled\n') else None
    try:
        remove(marker)
        # Establish ownership before replacing code, so every interrupted
        # update can be repaired even if its helper digest no longer matches.
        save_json(manifest_path, new_manifest)
        atomic(helper, helper_bytes)
        if agent_user:
            if existing is None:
                if not codex_mutate(d, environment, ['add', 'oc-ui', '--', d['node'], helper]): fail(24)
                codex_added = True
            if codex_get(d, environment) != expected: fail(24)
        else:
            slot(current, True)['oc-ui'] = expected
            save_json(config_path, current)
        # Protocol self-check has no agent payload and no credentials. A
        # persistent registration still does not establish runtime visibility.
        initialize = b'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"oc-ui-check","version":"1"}}}\n'
        try:
            result = subprocess.run([d['node'], helper], input=initialize,
              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=5,
              env={'HOME':d['home'] if agent_user else '/root','PATH':'/usr/bin:/bin'})
            rows = result.stdout.splitlines()
            response = json.loads(rows[0]) if len(rows) == 1 and len(rows[0]) <= 65536 else {}
            if result.returncode != 0 or response.get('id') != 1 or 'result' not in response: fail(24)
        except SetupError: raise
        except Exception: fail(24)
        atomic(marker, b'enabled\n')
    except Exception:
        # Restore only the entry this attempt wrote, preserving other keys
        # if the CLI or another actor updated the config during this attempt.
        try:
            if agent_user:
                if codex_added: codex_mutate(d, environment, ['remove', 'oc-ui'])
            else:
                latest = read_json(config_path)
                entries = slot(latest, True)
                if entries.get('oc-ui') == expected:
                    if existing is None: entries.pop('oc-ui', None)
                    else: entries['oc-ui'] = existing
                    save_json(config_path, latest)
            for path, previous in [(helper,old_helper),(manifest_path,old_manifest),(marker,rollback_marker)]:
                if previous is None: remove(path)
                else: atomic(path, previous)
        except Exception:
            # A partial rollback must still leave new tool calls disabled.
            try: remove(marker)
            except Exception: pass
        raise
    sys.exit(0)
try: main()
except SetupError as error: sys.exit(error.code)
except Exception: sys.exit(24)
''';
