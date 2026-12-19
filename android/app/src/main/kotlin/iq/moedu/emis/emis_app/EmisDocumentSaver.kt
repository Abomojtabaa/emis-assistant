package iq.moedu.emis.emis_app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Shared save flow for generated files. The Storage Access Framework owns
 * destination selection and the granted URI, including cloud providers.
 */
class EmisDocumentSaver(private val activity: Activity) {
    private data class Pending(val bytes: ByteArray, val result: MethodChannel.Result)
    private var pending: Pending? = null
    private val requestCode = 0x6E41

    companion object {
        private val suffixAfter = Regex(
            """^(.+)\.([A-Za-z0-9]{1,12})\s*\((\d+)\)(?:\.\2)?$""",
            RegexOption.IGNORE_CASE
        )
        private val suffixBefore = Regex("""^(.+?)\s+\((\d+)\)(\.[A-Za-z0-9]{1,12})$""")
        internal fun normalizeName(name: String): String {
            suffixAfter.matchEntire(name)?.let {
                return it.groupValues[1] + "(" + it.groupValues[3] + ")." + it.groupValues[2]
            }
            suffixBefore.matchEntire(name)?.let {
                return it.groupValues[1] + "(" + it.groupValues[2] + ")" + it.groupValues[3]
            }
            return name
        }

        internal fun mimeType(name: String): String {
            return when (val extension = name.substringAfterLast('.', "").lowercase()) {
                "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                "xls" -> "application/vnd.ms-excel"
                "pdf" -> "application/pdf"
                "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                "png" -> "image/png"
                "jpg", "jpeg" -> "image/jpeg"
                "zip" -> "application/zip"
                "csv" -> "text/csv"
                else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                    ?: "application/octet-stream"
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "save") { result.notImplemented(); return }
        if (pending != null) { result.error("SAVE_BUSY", "توجد عملية حفظ جارية.", null); return }
        val name = normalizeName(call.argument<String>("fileName").orEmpty().trim())
        val bytes = call.argument<ByteArray>("bytes")
        if (name.isEmpty() || bytes == null || bytes.isEmpty()) {
            result.error("SAVE_INVALID", "اسم الملف أو محتواه غير صالح.", null)
            return
        }
        pending = Pending(bytes, result)
        try {
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mimeType(name)
                putExtra(Intent.EXTRA_TITLE, name)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, requestCode)
        } catch (e: Exception) {
            pending = null
            result.error("SAVE_PICKER", e.message, null)
        }
    }

    private fun displayName(uri: Uri): String? {
        return activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
            null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    }

    fun onActivityResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != requestCode) return false
        val job = pending ?: return true
        val chosen = data?.data
        if (resultCode != Activity.RESULT_OK || chosen == null) {
            pending = null
            job.result.success(null)
            return true
        }
        Thread {
            try {
                var uri = chosen
                val current = displayName(uri)
                if (current != null) {
                    val normalized = normalizeName(current)
                    if (normalized != current) {
                        // Rename the selected document before writing any data.
                        // Providers own collision handling; never open a sibling
                        // by guessing its path, or overwrite it ourselves.
                        uri = DocumentsContract.renameDocument(activity.contentResolver,
                            uri, normalized)
                            ?: throw IllegalStateException("تعذر تصحيح اسم الملف في موقع الحفظ.")
                        val actual = displayName(uri)
                        if (actual != null && normalizeName(actual) != actual) {
                            throw IllegalStateException("موقع الحفظ لم يقبل الاسم المصحح. اختر اسماً آخر.")
                        }
                    }
                }
                activity.contentResolver.openOutputStream(uri, "wt")?.use { stream ->
                    stream.write(job.bytes)
                    stream.flush()
                } ?: throw IllegalStateException("تعذر فتح الملف للكتابة.")
                val saved = uri.toString()
                activity.runOnUiThread {
                    pending = null
                    job.result.success(saved)
                }
            } catch (e: Exception) {
                activity.runOnUiThread {
                    pending = null
                    job.result.error("SAVE_FAILED", e.message ?: "تعذر حفظ الملف.", null)
                }
            }
        }.start()
        return true
    }
}
