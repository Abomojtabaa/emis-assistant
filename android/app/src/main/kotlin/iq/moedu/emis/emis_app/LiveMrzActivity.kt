package iq.moedu.emis.emis_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Bundle
import android.util.Size
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.abs

/** Private, live MRZ scanner. No still photos, storage, logging, or network transfer. */
class LiveMrzActivity : ComponentActivity() {
    private lateinit var previewView: PreviewView
    private lateinit var status: TextView
    private val worker = Executors.newSingleThreadExecutor()
    private val recognizer by lazy { TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS) }
    @Volatile private var recognizerUsed = false
    private var provider: ProcessCameraProvider? = null
    private var analysis: ImageAnalysis? = null
    private var preview: Preview? = null
    @Volatile private var done = false
    private var candidate: Td1Key? = null
    private var matchingFrames = 0
    private var recognitionFailures = 0
    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) startCamera() else fail("CAMERA_PERMISSION")
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE or WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setResult(Activity.RESULT_CANCELED)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(15, 23, 42))
            fitsSystemWindows = true
        }
        val heading = TextView(this).apply {
            text = "مسح البطاقة الوطنية تلقائياً"
            textSize = 22f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(16, 28, 16, 16)
        }
        val guide = TextView(this).apply {
            text = "اجعل أسطر MRZ الثلاثة أفقية وواضحة داخل الكاميرا. لا تضغط زر التصوير."
            textSize = 16f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(24, 0, 24, 18)
        }
        previewView = PreviewView(this).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FIT_CENTER
        }
        status = TextView(this).apply {
            text = "جارٍ تشغيل الكاميرا…"
            textSize = 17f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(20, 20, 20, 20)
        }
        val cancel = Button(this).apply {
            text = "إلغاء المسح"
            setOnClickListener { done = true; finish() }
        }
        root.addView(heading)
        root.addView(guide)
        root.addView(previewView, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(status)
        root.addView(cancel, LinearLayout.LayoutParams(-1, -2).apply {
            setMargins(24, 0, 24, 24)
        })
        setContentView(root)
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            startCamera()
        } else {
            permission.launch(Manifest.permission.CAMERA)
        }
    }

    private fun startCamera() {
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            if (done || isDestroyed || isFinishing) return@addListener
            try {
                val cameraProvider = future.get()
                provider = cameraProvider
                val p = Preview.Builder().build()
                p.setSurfaceProvider(previewView.surfaceProvider)
                val a = ImageAnalysis.Builder()
                    .setTargetResolution(Size(1920, 1080))
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                preview = p
                analysis = a
                a.setAnalyzer(worker) { frame -> analyze(frame) }
                cameraProvider.bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, p, a)
                status.text = "بانتظار أسطر MRZ صحيحة… قرّب البطاقة وثبّتها"
            } catch (_: Exception) {
                fail("CAMERA_START_FAILED")
            }
        }, ContextCompat.getMainExecutor(this))
    }

    @androidx.annotation.OptIn(ExperimentalGetImage::class)
    private fun analyze(frame: ImageProxy) {
        if (done) {
            frame.close()
            return
        }
        val media = frame.image
        if (media == null) {
            frame.close()
            return
        }
        try {
            recognizerUsed = true
            val image = InputImage.fromMediaImage(media, frame.imageInfo.rotationDegrees)
            recognizer.process(image).addOnCompleteListener(ContextCompat.getMainExecutor(this)) { task ->
                frame.close()
                if (done || isFinishing || isDestroyed ||
                    !lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return@addOnCompleteListener
                if (!task.isSuccessful) {
                    candidate = null
                    matchingFrames = 0
                    recognitionFailures++
                    if (recognitionFailures >= 8) fail("OCR_ENGINE_FAILED")
                    else status.text = "تعذر تحليل الإطار، جارٍ إعادة المسح…"
                    return@addOnCompleteListener
                }
                recognitionFailures = 0
                val key = parseFrame(task.result)
                if (key == null) {
                    candidate = null
                    matchingFrames = 0
                    status.text = "وجّه الكاميرا نحو MRZ وثبّت البطاقة حتى يتم التحقق"
                } else {
                    if (candidate == key) matchingFrames++ else {
                        candidate = key
                        matchingFrames = 1
                    }
                    status.text = "تم التعرف على MRZ، جارٍ تأكيد القراءة…"
                    // A shortened optional tail may be unreadable. Require an extra matching
                    // frame when only the three access-field check digits are available.
                    if (matchingFrames >= if (key.checks == 4) 2 else 3) {
                        done = true
                        candidate = null
                        // Return only the three verified access fields to the private caller.
                        setResult(Activity.RESULT_OK, Intent().apply {
                            putExtra("document", key.document)
                            putExtra("birth", key.birth)
                            putExtra("expiry", key.expiry)
                            putExtra("checks", key.checks.toString())
                        })
                        finish()
                    }
                }
            }
        } catch (_: Exception) {
            frame.close()
            runOnUiThread { if (!done) fail("OCR_ENGINE_FAILED") }
        }
    }

    // OCR may split a printed row into several blocks. Rejoin only text segments
    // at the same vertical position, never invent missing characters.
    private fun parseFrame(text: Text): Td1Key? {
        val candidates = mutableSetOf<Td1Key>()
        Td1Key.parse(text.text)?.let { candidates.add(it) }
        val lines = text.textBlocks.flatMap { it.lines }.mapNotNull { line ->
            line.boundingBox?.let { box -> Pair(box, line.text) }
        }.sortedBy { it.first.centerY() }
        val rows = mutableListOf<MutableList<Pair<android.graphics.Rect, String>>>()
        for (line in lines) {
            val previous = rows.lastOrNull()
            val anchor = previous?.firstOrNull()?.first
            if (previous != null && anchor != null &&
                abs(line.first.centerY() - anchor.centerY()) <= minOf(line.first.height(), anchor.height()) * 0.45f) {
                previous.add(line)
            } else {
                rows.add(mutableListOf(line))
            }
        }
        val grouped = rows.joinToString("\n") { row ->
            row.sortedBy { it.first.left }.joinToString("") { it.second }
        }
        Td1Key.parse(grouped)?.let { candidates.add(it) }
        if (candidates.map { it.copy(checks = 0) }.distinct().size != 1) return null
        return candidates.maxByOrNull { it.checks }
    }

    private fun fail(code: String) {
        if (done) return
        done = true
        setResult(Activity.RESULT_CANCELED, Intent().putExtra("errorCode", code))
        finish()
    }

    override fun onStop() {
        candidate = null
        matchingFrames = 0
        super.onStop()
    }

    override fun onDestroy() {
        done = true
        analysis?.clearAnalyzer()
        val p = preview
        val a = analysis
        if (p != null && a != null) {
            try { provider?.unbind(p, a) } catch (_: Exception) {}
        }
        if (recognizerUsed) {
            try { recognizer.close() } catch (_: Exception) {}
        }
        worker.shutdown()
        super.onDestroy()
    }

    private data class Td1Key(val document: String, val birth: String, val expiry: String, val checks: Int) {
        companion object {
            private fun digit(value: String): Int {
                val weights = intArrayOf(7, 3, 1)
                var sum = 0
                for ((index, c) in value.withIndex()) {
                    val v = when (c) {
                        '<' -> 0
                        in '0'..'9' -> c - '0'
                        in 'A'..'Z' -> c - 'A' + 10
                        else -> return -1
                    }
                    sum += v * weights[index % 3]
                }
                return sum % 10
            }
            private fun check(value: String, c: Char) = c in '0'..'9' && digit(value) == c - '0'
            private fun date(value: String): Boolean {
                if (!value.matches(Regex("[0-9]{6}"))) return false
                val year = 2000 + value.substring(0, 2).toInt()
                val month = value.substring(2, 4).toInt()
                val day = value.substring(4, 6).toInt()
                val maxDay = when (month) {
                    2 -> if (year % 4 == 0) 29 else 28
                    4, 6, 9, 11 -> 30
                    in 1..12 -> 31
                    else -> 0
                }
                return day in 1..maxDay
            }
            fun parse(text: String): Td1Key? {
                val rows = text.uppercase(Locale.ROOT).lineSequence().map {
                    it.replace(Regex("\\s+"), "").replace('‹', '<')
                        .replace('〈', '<').replace('＜', '<').replace("«", "<<")
                }.filter { it.isNotEmpty() }.toList()
                val matches = mutableSetOf<Td1Key>()
                for (i in 0 until rows.size - 1) {
                    val a = rows[i]
                    val b = rows[i + 1]
                    // Accept only complete, unchanged access-field prefixes with valid check digits.
                    // OCR can omit non-key filler characters at the right edge. Never reconstruct
                    // or guess any document number or date, and never ignore a readable bad
                    // composite digit when both rows are complete.
                    if (!a.matches(Regex("I[A-Z<]IRQ[A-Z0-9<]{9}[0-9][A-Z0-9<]{0,15}")) ||
                        !b.matches(Regex("[0-9]{7}[MFX<][0-9]{7}IRQ[A-Z0-9<]{0,12}"))) continue
                    val doc = a.substring(5, 14)
                    val birth = b.substring(0, 6)
                    val expiry = b.substring(8, 14)
                    if (!check(doc, a[14]) || !check(birth, b[6]) ||
                        !check(expiry, b[14]) || !date(birth) || !date(expiry) ||
                        doc.none { it != '<' }) continue
                    var checks = 3
                    if (a.length == 30 && b.length == 30) {
                        val composite = a.substring(5, 30) + b.substring(0, 7) +
                            b.substring(8, 15) + b.substring(18, 29)
                        if (!check(composite, b[29])) continue
                        checks = 4
                    }
                    matches.add(Td1Key(doc, birth, expiry, checks))
                }
                if (matches.map { it.copy(checks = 0) }.distinct().size != 1) return null
                return matches.maxByOrNull { it.checks }
            }
        }
    }
}
