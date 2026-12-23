package com.azx8788.opencode.mini

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * FGS-02 regression lock: every foreground service timeout callback must
 * leave the foreground and stop unconditionally. A stop bound to the callback's
 * start id is ignored once a later start request arrived, and Android then
 * ends the app for an overdue foreground service.
 *
 * These services depend on process-wide native state, so the source contract
 * is asserted directly (and the manifest keeps the list complete).
 */
class ForegroundTimeoutStopTest {
    private val packageDir = "src/main/kotlin/com/azx8788/opencode/mini"

    private fun source(name: String): String {
        val candidates = listOf(
            File("$packageDir/$name.kt"),
            File("app/$packageDir/$name.kt"),
            File("android/app/$packageDir/$name.kt"),
        )
        val file = candidates.firstOrNull { it.isFile }
            ?: error("Cannot find $name.kt from ${File(".").absolutePath}")
        return file.readText()
    }

    private fun manifest(): String = listOf(
        File("src/main/AndroidManifest.xml"),
        File("app/src/main/AndroidManifest.xml"),
        File("android/app/src/main/AndroidManifest.xml"),
    ).firstOrNull { it.isFile }?.readText()
        ?: error("Cannot find AndroidManifest.xml from ${File(".").absolutePath}")

    private fun methodBody(source: String, signature: String): String {
        val start = source.indexOf(signature)
        assertTrue("Missing $signature", start >= 0)
        val open = source.indexOf('{', start + signature.length)
        assertTrue("Missing body for $signature", open >= 0)
        var depth = 0
        for (i in open until source.length) {
            when (source[i]) {
                '{' -> depth++
                '}' -> {
                    depth--
                    if (depth == 0) return source.substring(open + 1, i)
                }
            }
        }
        error("Unclosed body for $signature")
    }

    private fun assertStopsUnconditionally(service: String, body: String) {
        // Comments above the stop call explain the old bug; the contract is
        // about executable code, so strip line and block comments first.
        val code = body
            .replace(Regex("""/\*.*?\*/""", RegexOption.DOT_MATCHES_ALL), "")
            .lineSequence()
            .filterNot { it.trimStart().startsWith("//") }
            .joinToString("\n")
        assertTrue("$service timeout must call stopSelf()", code.contains("stopSelf()"))
        assertFalse(
            "$service timeout must not stop by start id",
            code.contains("stopSelf(startId)") || code.contains("stopSelfResult("),
        )
    }

    @Test
    fun everyForegroundServiceInTheManifestHasATimeoutStopUnderTest() {
        val names = Regex(
            """<service\b(?=[^>]*android:foregroundServiceType)([^>]*)>""",
            RegexOption.DOT_MATCHES_ALL,
        ).findAll(manifest()).map { match ->
            Regex("android:name=\"\\.([A-Za-z0-9_.]+)\"").find(match.groupValues[1])?.groupValues?.get(1)
                ?: error("Foreground service without a class name: ${match.value}")
        }.toSet()
        assertTrue(
            "Manifest foreground services changed: $names",
            names.containsAll(setOf("BuiltinServerService", "SetupService", "BackgroundConnectionService")),
        )
        for (name in names) {
            assertTrue(
                "$name must override onTimeout(startId, fgsType)",
                source(name).contains("override fun onTimeout(startId: Int, fgsType: Int)"),
            )
        }
    }

    @Test
    fun builtinServerStopsBeforeTearingDownTheRuntime() {
        val body = methodBody(
            source("BuiltinServerService"),
            "override fun onTimeout(startId: Int, fgsType: Int)",
        )
        assertStopsUnconditionally("BuiltinServerService", body)
        val release = body.indexOf("releaseStatus()")
        val stop = body.indexOf("stopSelf()")
        val worker = body.indexOf("Thread({")
        val runtime = body.indexOf("stopRuntime(")
        assertTrue("releaseStatus before stop", release >= 0 && release < stop)
        assertTrue("stop before worker cleanup", stop < worker)
        assertTrue("stopRuntime runs on the worker", worker < runtime)
        val mainPrefix = body.substring(0, worker)
        assertFalse(mainPrefix.contains("BuiltinLinux.get"))
        assertFalse(mainPrefix.contains("cancelPendingRestore("))
        assertFalse(mainPrefix.contains("requestServerStop("))
    }

    @Test
    fun setupStopsBeforeRevokingOrCancellingSetupWork() {
        val body = methodBody(
            source("SetupService"),
            "override fun onTimeout(startId: Int, fgsType: Int)",
        )
        assertStopsUnconditionally("SetupService", body)
        val foreground = body.indexOf("stopForeground(")
        val stop = body.indexOf("stopSelf()")
        val worker = body.indexOf("Thread({")
        assertTrue("stopForeground before stopSelf", foreground >= 0 && foreground < stop)
        assertTrue("stopSelf before worker cleanup", stop < worker)
        val mainPrefix = body.substring(0, worker)
        assertFalse(mainPrefix.contains("BuiltinLinux.get"))
        assertFalse(mainPrefix.contains("revokeSetupWork("))
        assertFalse(mainPrefix.contains("SetupRunner.get"))
        val workerTail = body.substring(worker)
        assertTrue(workerTail.contains("revokeSetupWork("))
        assertTrue(workerTail.contains("SetupRunner.get("))
    }

    @Test
    fun backgroundConnectionStopsUnconditionallyOnBothTimeouts() {
        val source = source("BackgroundConnectionService")
        val live = methodBody(source, "override fun onTimeout(startId: Int, fgsType: Int)")
        assertStopsUnconditionally("BackgroundConnectionService live timeout", live)
        assertTrue("live timeout keeps the paused notification", live.contains("pausedByAndroid"))
        val short = methodBody(source, "override fun onTimeout(startId: Int)")
        assertStopsUnconditionally("BackgroundConnectionService short timeout", short)
    }
}
