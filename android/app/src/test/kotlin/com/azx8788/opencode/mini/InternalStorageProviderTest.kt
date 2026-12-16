package com.azx8788.opencode.mini

import android.Manifest
import android.app.Application
import android.content.pm.ProviderInfo
import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowContentResolver

// Ported from fix/storage-provider-projection @ c992b4e, whose Android 12
// regression job passed. Drive framework entry points, not only provider
// methods: DocumentsProvider.enforceTree() calls isChildDocument(), so a root
// that only declares FLAG_SUPPORTS_IS_CHILD still fails here.
//
// Attach the provider as Android does: exported, with URI grants, behind
// MANAGE_DOCUMENTS. test/android_manifest_provider_test.dart checks the real
// manifest registration separately, avoiding an application/server startup.
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [31], manifest = Config.NONE, application = Application::class)
class InternalStorageProviderTest {
    @get:Rule
    val outside = TemporaryFolder()

    private lateinit var provider: InternalStorageProvider
    private lateinit var authority: String
    private lateinit var privateRoot: File
    private lateinit var testRoot: File
    private lateinit var workspace: File
    private lateinit var nested: File
    private lateinit var note: File
    private lateinit var sibling: File
    private lateinit var siblingNote: File

    @Before
    fun setUp() {
        val context = RuntimeEnvironment.getApplication()
        authority = "${context.packageName}.internalstorage"
        privateRoot = context.filesDir.canonicalFile
        testRoot = File(privateRoot, "saf-test-${UUID.randomUUID()}")
        workspace = File(testRoot, "workspace").apply { check(mkdirs()) }
        nested = File(workspace, "nested").apply { check(mkdir()) }
        note = File(nested, "note.txt").apply { writeText("hello") }
        sibling = File(testRoot, "workspace-other").apply { check(mkdir()) }
        siblingNote = File(sibling, "note.txt").apply { writeText("private sibling") }

        // Register the attached provider with ContentResolver as well, so the
        // DocumentFile tests exercise a real client instead of calling the
        // provider's methods directly.
        provider = Robolectric.buildContentProvider(InternalStorageProvider::class.java)
            .create(
                ProviderInfo().apply {
                    name = InternalStorageProvider::class.java.name
                    packageName = context.packageName
                    this.authority = this@InternalStorageProviderTest.authority
                    exported = true
                    grantUriPermissions = true
                    readPermission = Manifest.permission.MANAGE_DOCUMENTS
                    writePermission = Manifest.permission.MANAGE_DOCUMENTS
                },
            )
            .get()
        // buildContentProvider attaches it but does not put it in the
        // resolver's provider map, which client queries use.
        ShadowContentResolver.registerProviderInternal(authority, provider)
    }

    @After
    fun tearDown() {
        if (::testRoot.isInitialized && testRoot.exists()) {
            // Collect first, then delete: a symlink must be removed as itself
            // and never followed out of the tree.
            val paths = Files.walk(testRoot.toPath()).use { stream ->
                stream.toList().sortedDescending()
            }
            paths.forEach { Files.delete(it) }
        }
    }

    @Test
    fun rootAdvertisesDirectoryGrantSupport() {
        provider.queryRoots(null).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals(
                InternalStorageProvider.ROOT_ID,
                cursor.getString(cursor.getColumnIndexOrThrow(Root.COLUMN_DOCUMENT_ID)),
            )
            val flags = cursor.getInt(cursor.getColumnIndexOrThrow(Root.COLUMN_FLAGS))
            // Without FLAG_SUPPORTS_IS_CHILD the system directory picker hides
            // this root, which is the reported failure.
            assertTrue(flags and Root.FLAG_SUPPORTS_IS_CHILD != 0)
            assertTrue(flags and Root.FLAG_SUPPORTS_CREATE != 0)
            assertTrue(flags and Root.FLAG_LOCAL_ONLY != 0)
            assertFalse(cursor.moveToNext())
        }
    }

    @Test
    fun rootAndDirectoryUseTheInstalledAppLabel() {
        val appInfo = RuntimeEnvironment.getApplication().applicationInfo
        val previous = appInfo.nonLocalizedLabel
        try {
            for (label in listOf("OpenCode Plus", "OpenCode Plus Preview")) {
                appInfo.nonLocalizedLabel = label
                provider.queryRoots(arrayOf(Root.COLUMN_TITLE)).use { cursor ->
                    assertTrue(cursor.moveToFirst())
                    assertEquals(label, cursor.getString(0))
                }
                provider.queryDocument(
                    InternalStorageProvider.ROOT_ID,
                    arrayOf(Document.COLUMN_DISPLAY_NAME),
                ).use { cursor ->
                    assertTrue(cursor.moveToFirst())
                    assertEquals(label, cursor.getString(0))
                }
            }
        } finally {
            appInfo.nonLocalizedLabel = previous
        }
    }

    @Test
    fun rootQueryHonorsSingleColumnProjection() {
        val projection = arrayOf(Root.COLUMN_FLAGS)
        provider.queryRoots(projection).use { cursor ->
            assertArrayEquals(projection, cursor.columnNames)
            assertTrue(cursor.moveToFirst())
            assertTrue(cursor.getInt(0) and Root.FLAG_SUPPORTS_IS_CHILD != 0)
            assertFalse(cursor.moveToNext())
        }
    }

    @Test
    fun rootQueryHonorsReorderedProjection() {
        val projection = arrayOf(Root.COLUMN_FLAGS, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_ROOT_ID)
        provider.queryRoots(projection).use { cursor ->
            assertArrayEquals(projection, cursor.columnNames)
            assertTrue(cursor.moveToFirst())
            assertTrue(cursor.getInt(0) and Root.FLAG_SUPPORTS_CREATE != 0)
            assertEquals(InternalStorageProvider.ROOT_ID, cursor.getString(1))
            assertEquals(InternalStorageProvider.ROOT_ID, cursor.getString(2))
        }
    }

    @Test
    fun documentQueryHonorsSingleColumnProjections() {
        for (directory in listOf(privateRoot, workspace, nested)) {
            val projection = arrayOf(Document.COLUMN_MIME_TYPE)
            provider.queryDocument(id(directory), projection).use { cursor ->
                assertArrayEquals(projection, cursor.columnNames)
                assertTrue(cursor.moveToFirst())
                assertEquals(Document.MIME_TYPE_DIR, cursor.getString(0))
            }
        }
        val projection = arrayOf(Document.COLUMN_SIZE)
        provider.queryDocument(id(note), projection).use { cursor ->
            assertArrayEquals(projection, cursor.columnNames)
            assertTrue(cursor.moveToFirst())
            assertEquals(note.length(), cursor.getLong(0))
        }
    }

    @Test
    fun frameworkDocumentQueryHonorsReorderedProjection() {
        val projection = arrayOf(
            Document.COLUMN_SIZE,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_LAST_MODIFIED,
        )
        requireNotNull(provider.query(documentUri(workspace, note), projection, null, null)).use {
            cursor ->
            assertArrayEquals(projection, cursor.columnNames)
            assertTrue(cursor.moveToFirst())
            assertEquals(note.length(), cursor.getLong(0))
            assertEquals("text/plain", cursor.getString(1))
            assertEquals(note.name, cursor.getString(2))
            assertEquals(id(note), cursor.getString(3))
            assertEquals(note.lastModified(), cursor.getLong(4))
            assertFalse(cursor.moveToNext())
        }
    }

    @Test
    fun childQueryHonorsSingleColumnProjections() {
        val mimeProjection = arrayOf(Document.COLUMN_MIME_TYPE)
        provider.queryChildDocuments(id(workspace), mimeProjection, sortOrder = null)
            .use { cursor ->
                assertArrayEquals(mimeProjection, cursor.columnNames)
                assertTrue(cursor.moveToFirst())
                assertEquals(Document.MIME_TYPE_DIR, cursor.getString(0))
                assertFalse(cursor.moveToNext())
            }
        val sizeProjection = arrayOf(Document.COLUMN_SIZE)
        provider.queryChildDocuments(id(nested), sizeProjection, sortOrder = null)
            .use { cursor ->
                assertArrayEquals(sizeProjection, cursor.columnNames)
                assertTrue(cursor.moveToFirst())
                assertEquals(note.length(), cursor.getLong(0))
                assertFalse(cursor.moveToNext())
            }
    }

    @Test
    fun frameworkChildQueryHonorsReorderedProjection() {
        val projection = arrayOf(
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_SIZE,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_DOCUMENT_ID,
        )
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri(workspace), id(nested))
        requireNotNull(provider.query(uri, projection, null, null)).use { cursor ->
            assertArrayEquals(projection, cursor.columnNames)
            assertTrue(cursor.moveToFirst())
            assertEquals(note.name, cursor.getString(0))
            assertEquals(note.length(), cursor.getLong(1))
            assertEquals("text/plain", cursor.getString(2))
            assertEquals(id(note), cursor.getString(3))
            assertFalse(cursor.moveToNext())
        }
    }

    @Test
    fun unknownProjectionColumnsRemainNull() {
        val projection = arrayOf("unsupported_column", Document.COLUMN_MIME_TYPE)
        provider.queryDocument(id(nested), projection).use { cursor ->
            assertArrayEquals(projection, cursor.columnNames)
            assertTrue(cursor.moveToFirst())
            assertTrue(cursor.isNull(0))
            assertEquals(Document.MIME_TYPE_DIR, cursor.getString(1))
        }
    }

    @Test
    fun emptyProjectionDoesNotFallBackToDefaultColumns() {
        provider.queryDocument(id(note), emptyArray()).use { cursor ->
            assertEquals(0, cursor.columnCount)
            assertEquals(1, cursor.count)
        }
    }

    @Test
    fun nullProjectionStillReturnsDefaultDocumentMetadata() {
        val defaultColumns = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_SIZE,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_LAST_MODIFIED,
            Document.COLUMN_FLAGS,
        )
        provider.queryDocument(id(note), null).use { cursor ->
            assertArrayEquals(defaultColumns, cursor.columnNames)
            assertTrue(cursor.moveToFirst())
            assertEquals(id(note), cursor.getString(0))
            assertEquals(note.name, cursor.getString(1))
            assertEquals(note.length(), cursor.getLong(2))
            assertEquals("text/plain", cursor.getString(3))
            assertEquals(note.lastModified(), cursor.getLong(4))
            assertTrue(cursor.getInt(5) and Document.FLAG_SUPPORTS_WRITE != 0)
        }
    }

    @Test
    fun treeGrantServesDocumentFileStyleMetadata() {
        // DocumentFile reads metadata one column at a time and always reads
        // column zero. It calls ContentResolver.query() with the pre-Android-O
        // five-argument form; Robolectric passes that straight to
        // ContentProvider.query(), which DocumentsProvider rejects with
        // UnsupportedOperationException, and DocumentFile swallows it into a
        // null cursor. The platform instead converts the call to the Bundle
        // form, so these queries take the transport production uses.
        val directoryUri = documentUri(workspace, workspace)
        assertEquals(Document.MIME_TYPE_DIR, column(directoryUri, Document.COLUMN_MIME_TYPE))
        assertEquals(workspace.name, column(directoryUri, Document.COLUMN_DISPLAY_NAME))
        assertEquals(
            workspace.lastModified().toString(),
            column(directoryUri, Document.COLUMN_LAST_MODIFIED),
        )

        val childrenUri =
            DocumentsContract.buildChildDocumentsUriUsingTree(treeUri(workspace), id(workspace))
        val names = mutableListOf<String>()
        requireNotNull(
            RuntimeEnvironment.getApplication().contentResolver
                .query(childrenUri, arrayOf(Document.COLUMN_DISPLAY_NAME), Bundle.EMPTY, null),
        ).use { cursor ->
            while (cursor.moveToNext()) names += cursor.getString(0)
        }
        assertEquals(listOf(nested.name), names)

        val fileUri = documentUri(workspace, note)
        assertEquals("text/plain", column(fileUri, Document.COLUMN_MIME_TYPE))
        assertEquals(note.name, column(fileUri, Document.COLUMN_DISPLAY_NAME))
        assertEquals(note.length().toString(), column(fileUri, Document.COLUMN_SIZE))
        assertEquals(
            note.lastModified().toString(),
            column(fileUri, Document.COLUMN_LAST_MODIFIED),
        )
    }

    @Test
    fun rootGrantContainsDirectAndNestedDocuments() {
        assertTrue(provider.isChildDocument(InternalStorageProvider.ROOT_ID, id(testRoot)))
        assertTrue(provider.isChildDocument(InternalStorageProvider.ROOT_ID, id(note)))
    }

    @Test
    fun directoryGrantContainsChildrenAndGrandchildren() {
        assertTrue(provider.isChildDocument(id(workspace), id(nested)))
        assertTrue(provider.isChildDocument(id(workspace), id(note)))
    }

    @Test
    fun directoryGrantDoesNotContainSiblingWithTheSamePrefix() {
        assertFalse(provider.isChildDocument(id(workspace), id(sibling)))
        assertFalse(provider.isChildDocument(id(workspace), id(siblingNote)))
    }

    @Test
    fun directoryAndItsAncestorsAreNotItsDescendants() {
        assertFalse(provider.isChildDocument(id(workspace), id(workspace)))
        assertFalse(provider.isChildDocument(id(workspace), id(testRoot)))
        assertFalse(provider.isChildDocument(id(workspace), InternalStorageProvider.ROOT_ID))
    }

    @Test
    fun rootGrantCannotBrowseOrOpenTemporaryBackups() {
        val root = InternalStorageProvider.ROOT_ID
        val name = InternalStorageProvider.BACKUP_STAGING
        assertThrows(FileNotFoundException::class.java) {
            provider.createDocument(root, Document.MIME_TYPE_DIR, name)
        }
        val staging = File(privateRoot, name)
        check(staging.mkdir())
        try {
            val staged = File(staging, "export-test/config/secrets.json")
            check(staged.parentFile!!.mkdirs())
            staged.writeText("{}")
            provider.queryChildDocuments(root, arrayOf(Document.COLUMN_DOCUMENT_ID), sortOrder = null).use { rows ->
                while (rows.moveToNext()) assertFalse(rows.getString(0) == name)
            }
            assertFalse(provider.isChildDocument(root, id(staged)))
            assertThrows(FileNotFoundException::class.java) {
                provider.openDocument(id(staged), "r", null)
            }
            val alias = File(workspace, "alias")
            Files.createSymbolicLink(alias.toPath(), staged.toPath())
            assertFalse(provider.isChildDocument(root, id(alias)))
            assertTrue(provider.isChildDocument(root, id(note)))
        } finally {
            staging.deleteRecursively()
        }
    }

    @Test
    fun filesAndMissingDocumentsCannotGrantChildren() {
        assertFalse(provider.isChildDocument(null, id(note)))
        assertFalse(provider.isChildDocument(id(workspace), null))
        assertFalse(provider.isChildDocument(id(note), id(nested)))
        assertFalse(provider.isChildDocument(id(workspace), id(File(workspace, "missing"))))
        assertFalse(provider.isChildDocument(id(File(testRoot, "missing")), id(note)))
    }

    @Test
    fun traversalCannotLeaveThePrivateRoot() {
        val external = outside.newFile("outside.txt")
        val escapeId = privateRoot.toPath().relativize(external.toPath()).toString()
        assertFalse(provider.isChildDocument(InternalStorageProvider.ROOT_ID, escapeId))
        assertFalse(provider.isChildDocument(escapeId, id(note)))
    }

    @Test
    fun absolutePathCannotLeaveThePrivateRoot() {
        val external = outside.newFile("outside.txt")
        // A document id is always relative to filesDir, so an absolute path
        // cannot name a file outside it.
        assertFalse(
            provider.isChildDocument(InternalStorageProvider.ROOT_ID, external.absolutePath),
        )
        assertFalse(provider.isChildDocument(id(workspace), external.absolutePath))
    }

    @Test
    fun traversalCannotLeaveTheGrantedSubdirectory() {
        val escapeId = "${id(workspace)}/../workspace-other/note.txt"
        assertFalse(provider.isChildDocument(id(workspace), escapeId))
    }

    @Test
    fun symlinkCannotLeaveThePrivateRoot() {
        val external = outside.newFile("outside.txt")
        val link = File(workspace, "outside-link")
        Files.createSymbolicLink(link.toPath(), external.toPath())
        assertFalse(provider.isChildDocument(InternalStorageProvider.ROOT_ID, id(link)))
        assertFalse(provider.isChildDocument(id(workspace), id(link)))
    }

    @Test
    fun symlinkCannotLeaveTheGrantedSubdirectory() {
        val link = File(workspace, "sibling-link")
        Files.createSymbolicLink(link.toPath(), sibling.toPath())
        val linkedNote = File(link, "note.txt")
        assertFalse(provider.isChildDocument(id(workspace), id(linkedNote)))
        // The whole-root grant still covers it: it stays inside filesDir.
        assertTrue(provider.isChildDocument(InternalStorageProvider.ROOT_ID, id(linkedNote)))
    }

    @Test
    fun frameworkCanQueryNestedDirectoryThroughATreeGrant() {
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri(workspace), id(nested))
        // ContentProvider.query() is nullable in the platform API; the
        // provider under test answers with a cursor, and a null here is a
        // failure worth naming rather than a crash inside the block.
        requireNotNull(provider.query(uri, null, null, null)).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals(
                id(note),
                cursor.getString(cursor.getColumnIndexOrThrow(Document.COLUMN_DOCUMENT_ID)),
            )
            assertFalse(cursor.moveToNext())
        }
    }

    @Test
    fun frameworkCanReadAndWriteFileThroughATreeGrant() {
        val uri = documentUri(workspace, note)
        ParcelFileDescriptor.AutoCloseInputStream(provider.openFile(uri, "r")).use {
            assertEquals("hello", it.readBytes().toString(Charsets.UTF_8))
        }
        ParcelFileDescriptor.AutoCloseOutputStream(provider.openFile(uri, "wt")).use {
            it.write("updated".toByteArray(Charsets.UTF_8))
        }
        assertEquals("updated", note.readText())
    }

    @Test
    fun frameworkRefusesQueriesAndOpensOutsideTheTreeGrant() {
        val uri = documentUri(workspace, siblingNote)
        assertThrows(SecurityException::class.java) {
            provider.query(uri, null, null, null)
        }
        assertThrows(SecurityException::class.java) {
            provider.openFile(uri, "r")
        }
    }

    @Test
    fun newlyCreatedDocumentIsAccessibleThroughTheTreeGrant() {
        val createdId = provider.createDocument(id(workspace), "text/plain", "created.txt")
        assertTrue(provider.isChildDocument(id(workspace), createdId))
        val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri(workspace), createdId)
        requireNotNull(provider.query(uri, null, null, null)).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals(
                "created.txt",
                cursor.getString(cursor.getColumnIndexOrThrow(Document.COLUMN_DISPLAY_NAME)),
            )
        }
    }

    private fun id(file: File): String =
        if (file == privateRoot) InternalStorageProvider.ROOT_ID
        else file.relativeTo(privateRoot).invariantSeparatorsPath

    private fun column(uri: Uri, name: String): String? =
        requireNotNull(
            RuntimeEnvironment.getApplication().contentResolver
                .query(uri, arrayOf(name), Bundle.EMPTY, null),
        ).use { cursor ->
            assertArrayEquals(arrayOf(name), cursor.columnNames)
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }

    private fun treeUri(parent: File): Uri = DocumentsContract.buildTreeDocumentUri(authority, id(parent))

    private fun documentUri(parent: File, child: File): Uri =
        DocumentsContract.buildDocumentUriUsingTree(treeUri(parent), id(child))
}
