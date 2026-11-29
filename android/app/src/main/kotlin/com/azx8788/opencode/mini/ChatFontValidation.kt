package com.azx8788.opencode.mini

import android.content.Context
import android.graphics.Typeface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

private val fontId = Regex("[a-f0-9]{32}")

/** Unlike Flutter's font registration, Typeface.Builder reports a decode failure. */
internal fun registerChatFontValidation(context: Context, messenger: BinaryMessenger): MethodChannel {
    val files = context.filesDir
    return MethodChannel(
        messenger, "oc/chat_font", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue(),
    ).also { channel ->
        channel.setMethodCallHandler { call, result ->
            if (call.method != "validate") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val id = call.arguments as? String
            val valid = id != null && fontId.matches(id) && runCatching {
                val directory = File(files.canonicalFile, "chat_fonts")
                val file = File(directory, "$id.font")
                file.canonicalFile == file && file.isFile && file.length() in 1L..(32L * 1024 * 1024) &&
                    Typeface.Builder(file).build() != null
            }.getOrDefault(false)
            result.success(valid)
        }
    }
}
