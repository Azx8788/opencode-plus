package com.azx8788.opencode.mini

import android.content.Context
import android.os.Process as AndroidProcess
import android.system.Os
import java.io.File
import java.util.concurrent.TimeUnit

/** Android glue only: no account files, output receipts or diagnostic logging. */
internal class PhoneAgentAuthRuntime(
    context: Context,
    launch: (String, List<String>) -> Process,
    otherAgentOwners: () -> Set<Pair<Int, String>> = { emptySet() },
) {
    private companion object {
        const val POLL_MILLIS = 20L
        const val CLEANUP_SECONDS = 3L
    }
    private val deadline = ThreadLocal<PhoneAgentAuthDeadline>()
    private val before = ThreadLocal<Set<Pair<Int, String>>>()
    private val processInventory = PhoneAgentAuthInventory(
        { checkNotNull(File("/proc").listFiles()).toList() }, ::sameUid)
    private val tree = PhoneAgentAuthProcessTree(::processId, ::inventory, { pid, signal ->
        try { Os.kill(pid, signal) } catch (_: android.system.ErrnoException) { /* Exit raced the signal. */ }
    }, outsideOwners = otherAgentOwners)
    private val probe = PhoneAgentAuthProbe(
        start = { profile, argv ->
            val process = launch(profile, argv)
            // Even incomplete startup remains in the exact owner ledger.
            tree.track(process, before.get())
            process
        },
        stop = { tree.stop(it, checkNotNull(deadline.get()).drainNanos()) },
        prepare = { profile, agent ->
            val home = PhoneAgentPaths.resolve(context.filesDir, "linux/ubuntu/home/oc/.oc-profiles/$profile")
            check(home.isDirectory)
            before.set(inventory().map { it.pid to it.start }.toSet())
            true
        },
        waitFor = { process, seconds -> waitTracked(process, seconds) },
    )

    fun run(arguments: Map<*, *>): Map<String, Any?> {
        val request = PhoneAgentAuthRequest.parse(arguments) ?: return PhoneAgentAuthProjection.error("invalidContext")
        deadline.set(PhoneAgentAuthDeadline(request.timeoutSeconds))
        return try { probe.run(arguments) }
        finally { deadline.remove(); before.remove() }
    }
    fun blockProfile(profileId: String): Boolean {
        deadline.set(PhoneAgentAuthDeadline(CLEANUP_SECONDS))
        return try { probe.blockProfile(profileId) } finally { deadline.remove() }
    }

    private fun waitTracked(process: Process, seconds: Long): Boolean {
        check(seconds > 0)
        val budget = checkNotNull(deadline.get())
        do {
            tree.capture(process)
            if (process.waitFor(minOf(POLL_MILLIS, budget.executionMillis()), TimeUnit.MILLISECONDS)) {
                tree.capture(process)
                return true
            }
        } while (budget.executionMillis() > 0)
        return false
    }

    private fun processId(process: Process): Int? = try {
        process.javaClass.getDeclaredField("pid").run { isAccessible = true; getInt(process) }
    } catch (_: Exception) { null }

    private fun inventory(): List<PhoneAgentAuthProcessIdentity> = processInventory.snapshot()

    private fun sameUid(directory: File): Boolean = try {
        val uid = Os.stat(directory.absolutePath).st_uid
        if (uid == 0) {
            val value = File(directory, "status").readLines().firstOrNull { it.startsWith("Uid:") }
                ?.substringAfter(':')?.trim()?.split(Regex("\\s+"))?.firstOrNull()?.toIntOrNull()
            value == null || value == AndroidProcess.myUid()
        } else uid == AndroidProcess.myUid()
    } catch (_: Exception) { directory.exists() }
}
