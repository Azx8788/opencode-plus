package com.azx8788.opencode.mini

/** Closed diagnostics for setup; never persist the private agent's shell output. */
internal enum class AgentInstallerFailure(val code: String, val message: String) {
    START("agent_install_start", "The agent installer could not start. Try again."),
    LOCKED("agent_install_locked", "The agent installer lock is held. Wait and try again."),
    DOWNLOAD("agent_install_download", "The agent download could not be completed or verified."),
    RESTART("agent_install_restart", "The server refused to resume and a fresh download did not finish.");

    companion object {
        fun fromClaudeExit(exit: Int, scriptExit: Int?): AgentInstallerFailure? =
            if (exit != scriptExit) null else when (exit) {
                74 -> DOWNLOAD // setup_scripts.dart: restart-on-range policy
                75 -> LOCKED   // agent_scripts.dart: _claudeLock
                76 -> RESTART
                else -> null
            }
    }
}
