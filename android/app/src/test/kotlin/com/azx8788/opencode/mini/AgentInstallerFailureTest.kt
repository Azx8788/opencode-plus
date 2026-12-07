package com.azx8788.opencode.mini

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AgentInstallerFailureTest {
    @Test
    fun `only the authored and confirmed Claude exit codes become diagnostics`() {
        assertEquals(AgentInstallerFailure.DOWNLOAD, AgentInstallerFailure.fromClaudeExit(74, 74))
        assertEquals(AgentInstallerFailure.LOCKED, AgentInstallerFailure.fromClaudeExit(75, 75))
        assertEquals(AgentInstallerFailure.RESTART, AgentInstallerFailure.fromClaudeExit(76, 76))
        assertNull(AgentInstallerFailure.fromClaudeExit(75, null))
        assertNull(AgentInstallerFailure.fromClaudeExit(0, 76))
        assertNull(AgentInstallerFailure.fromClaudeExit(137, 137))
    }
}
