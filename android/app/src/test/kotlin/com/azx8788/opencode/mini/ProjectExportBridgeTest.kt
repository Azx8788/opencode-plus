package com.azx8788.opencode.mini

import android.app.Activity
import android.app.Application
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.util.zip.ZipInputStream
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [31], manifest = Config.NONE, application = Application::class)
class ProjectExportBridgeTest {
    private val uri = Uri.parse("content://test.documents/document/backup.zip")
    private val output = ByteArrayOutputStream()
    private lateinit var bridge: ProjectExportBridge
    private lateinit var staged: File
    private lateinit var plan: File
    private lateinit var cached: File

    @Before
    fun setUp() {
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        bridge = ProjectExportBridge(activity, object : BinaryMessenger {
            override fun send(channel: String, message: ByteBuffer?) = Unit
            override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) = Unit
            override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
        })
        shadowOf(activity.applicationContext.contentResolver).registerOutputStream(uri, output)
        val job = File(activity.filesDir, "${InternalStorageProvider.BACKUP_STAGING}/export-test")
        job.mkdirs()
        staged = File(job, "manifest.json").apply { writeText("{}") }
        plan = File(job, "export.plan")
        cached = File(activity.cacheDir, "cached.json").apply { writeText("{}") }
    }

    @After
    fun tearDown() {
        bridge.dispose()
        staged.parentFile!!.deleteRecursively()
        cached.delete()
    }

    @Test
    fun filesDirBackupProducesAReadableZipWithEveryEntry() {
        val settings = File(staged.parentFile, "config/settings.json")
        settings.parentFile!!.mkdirs()
        settings.writeText("{\"theme\":1}")
        plan.writeText("manifest.json\t$staged\nconfig/settings.json\t$settings\n")
        val bytes = staged.length() + settings.length()
        val result = bridge.runExport(uri, plan, 2, bytes)
        assertEquals(true, result["ok"])
        assertEquals(2, result["files"])
        assertEquals(bytes, result["bytes"])
        ZipInputStream(output.toByteArray().inputStream()).use { zip ->
            assertEquals("manifest.json", zip.nextEntry.name)
            assertEquals(staged.readText(), zip.readBytes().toString(Charsets.UTF_8))
            assertEquals("config/settings.json", zip.nextEntry.name)
            assertEquals(settings.readText(), zip.readBytes().toString(Charsets.UTF_8))
            assertNull(zip.nextEntry)
        }
    }

    @Test
    fun cacheSourcesCannotTurnIntoASuccessfulEmptyZip() {
        assertRejected("manifest.json\t$cached\n", 1)
        assertRejected("", 0)
    }

    @Test
    fun oneRejectedLineFailsTheWholeExport() {
        val valid = "manifest.json\t$staged\n"
        for (bad in listOf("bad row", "../bad\t$staged", "cache\t$cached", "missing\t$staged.gone")) {
            assertRejected("$valid$bad\n", 2)
        }
        assertRejected(valid, 2)
        assertRejected(valid, 1, staged.length() + 1)
    }

    private fun assertRejected(contents: String, files: Int, bytes: Long? = null) {
        plan.writeText(contents)
        val result = bridge.runExport(uri, plan, files, bytes)
        assertEquals(false, result["ok"])
        assertEquals("source", result["reason"])
    }
}
