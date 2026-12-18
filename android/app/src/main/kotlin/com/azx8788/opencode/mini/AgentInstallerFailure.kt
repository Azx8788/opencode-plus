package com.azx8788.opencode.mini

/** Closed diagnostics for setup; never persist the private agent's shell output. */
internal enum class AgentInstallerFailure(val code: String, val message: String) {
    START("agent_install_start", "The agent installer could not start. Try again.");
}
