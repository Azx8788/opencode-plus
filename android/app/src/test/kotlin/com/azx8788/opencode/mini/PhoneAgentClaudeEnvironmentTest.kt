package com.azx8788.opencode.mini

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhoneAgentClaudeEnvironmentTest {
    @Test
    fun `reads only the owned gateway variables`() {
        val values = PhoneAgentClaudeEnvironment.fromSettings(
            """{"env":{"ANTHROPIC_BASE_URL":"https://x.com","ANTHROPIC_AUTH_TOKEN":"secret","PATH":"/tmp"},"other":true}""",
        )

        assertEquals(setOf("ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN"), values.keys)
        assertEquals("https://x.com", values["ANTHROPIC_BASE_URL"])
        assertEquals("secret", values["ANTHROPIC_AUTH_TOKEN"])
    }

    @Test
    fun `a dual auth file fails closed`() {
        val values = PhoneAgentClaudeEnvironment.fromSettings(
            """{"env":{"ANTHROPIC_AUTH_TOKEN":"one","ANTHROPIC_API_KEY":"two"}}""",
        )

        assertFalse(values.containsKey("ANTHROPIC_AUTH_TOKEN"))
        assertFalse(values.containsKey("ANTHROPIC_API_KEY"))
    }

    @Test
    fun `a version suffix and unsafe values are refused`() {
        val values = PhoneAgentClaudeEnvironment.fromSettings(
            """{"env":{"ANTHROPIC_BASE_URL":"https://x.com/v1","ANTHROPIC_MODEL":"model\nname","API_TIMEOUT_MS":"600000"}}""",
        )

        assertFalse(values.containsKey("ANTHROPIC_BASE_URL"))
        assertFalse(values.containsKey("ANTHROPIC_MODEL"))
        assertEquals("600000", values["API_TIMEOUT_MS"])
    }

    @Test
    fun `malformed and unknown settings are empty`() {
        assertTrue(PhoneAgentClaudeEnvironment.fromSettings("not json").isEmpty())
        assertTrue(PhoneAgentClaudeEnvironment.fromSettings("{}").isEmpty())
        assertTrue(PhoneAgentClaudeEnvironment.fromSettings("[]").isEmpty())
    }
}
