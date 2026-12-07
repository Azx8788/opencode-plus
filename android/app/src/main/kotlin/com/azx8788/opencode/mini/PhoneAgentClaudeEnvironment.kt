package com.azx8788.opencode.mini

import org.json.JSONObject
import java.io.File

/** Reads only the gateway variables this app owns from Claude's settings file. */
internal object PhoneAgentClaudeEnvironment {
    private val allowed = setOf(
        "ANTHROPIC_BASE_URL",
        "ANTHROPIC_AUTH_TOKEN",
        "ANTHROPIC_API_KEY",
        "ANTHROPIC_MODEL",
        "ANTHROPIC_DEFAULT_OPUS_MODEL",
        "ANTHROPIC_DEFAULT_SONNET_MODEL",
        "ANTHROPIC_DEFAULT_HAIKU_MODEL",
        "ANTHROPIC_SMALL_FAST_MODEL",
        "API_TIMEOUT_MS",
        "CLAUDE_STREAM_FIRST_BYTE_TIMEOUT_MS",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
        "CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY",
        "CLAUDE_CODE_ATTRIBUTION_HEADER",
        "CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS",
    )

    fun fromSettings(raw: String): Map<String, String> {
        if (raw.length > 1_048_576) return emptyMap()
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return emptyMap()
        val env = root.optJSONObject("env") ?: return emptyMap()
        val values = linkedMapOf<String, String>()
        for (key in allowed) {
            val value = env.optString(key, "")
            if (value.isEmpty() || value.length > 4096 || value.any { it.code < 32 || it.code == 127 }) continue
            values[key] = value
        }
        // A hand-edited file must not reintroduce the dual-header conflict.
        if (values.containsKey("ANTHROPIC_AUTH_TOKEN") && values.containsKey("ANTHROPIC_API_KEY")) {
            values.remove("ANTHROPIC_AUTH_TOKEN")
            values.remove("ANTHROPIC_API_KEY")
        }
        val base = values["ANTHROPIC_BASE_URL"]
        if (base != null && base.endsWith("/v1")) values.remove("ANTHROPIC_BASE_URL")
        return values
    }

    /** Host-side presence check; secret values are read inside proot at launch. */
    fun hasSettings(profileRoot: File): Boolean = runCatching {
        val file = File(profileRoot, "claude/settings.json")
        if (!file.isFile || file.length() > 1_048_576) return false
        val canonicalRoot = profileRoot.canonicalFile
        file.canonicalFile.parentFile == File(canonicalRoot, "claude")
    }.getOrDefault(false)

    /**
     * Executed inside proot. Reads the settings file there and replaces this
     * process, so credentials never appear in the Android/proot command line.
     */
    val launcher = """
import json, os, sys
path = os.path.join(os.environ.get('CLAUDE_CONFIG_DIR', ''), 'settings.json')
allowed = ${allowed.joinToString(",", "\"", "\"")}
env = dict(os.environ)
try:
    with open(path, encoding='utf-8') as handle:
        values = json.load(handle).get('env', {})
    if isinstance(values, dict):
        applied = set()
        for key in allowed:
            value = values.get(key)
            if isinstance(value, str) and value and len(value) <= 4096 and not any(ord(c) < 32 or ord(c) == 127 for c in value):
                env[key] = value
                applied.add(key)
        if 'ANTHROPIC_AUTH_TOKEN' in applied:
            env.pop('ANTHROPIC_API_KEY', None)
        elif 'ANTHROPIC_API_KEY' in applied:
            env.pop('ANTHROPIC_AUTH_TOKEN', None)
except (OSError, ValueError, AttributeError):
    pass
if 'ANTHROPIC_AUTH_TOKEN' in env and 'ANTHROPIC_API_KEY' in env:
    env.pop('ANTHROPIC_AUTH_TOKEN', None)
    env.pop('ANTHROPIC_API_KEY', None)
if env.get('ANTHROPIC_BASE_URL', '').endswith('/v1'):
    env.pop('ANTHROPIC_BASE_URL', None)
if len(sys.argv) < 2:
    sys.exit(64)
os.execvpe(sys.argv[1], sys.argv[1:], env)
""".trimIndent()
}
