package iq.moedu.emis.emis_app

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import java.io.File
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import android.nfc.Tag
import android.nfc.NfcAdapter
import android.nfc.TagLostException
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.IOException
import android.os.Bundle
import android.nfc.tech.IsoDep
import android.os.Build
import android.os.SystemClock
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import net.sf.scuba.smartcards.IsoDepCardService
import net.sf.scuba.smartcards.CardServiceException
import org.jmrtd.BACKey
import org.jmrtd.PACEKeySpec
import org.jmrtd.PassportService
import org.jmrtd.lds.CardAccessFile
import org.jmrtd.lds.icao.COMFile
import org.jmrtd.lds.SODFile
import org.jmrtd.lds.icao.DG2File
import org.jmrtd.lds.PACEInfo
import org.jmrtd.lds.icao.DG1File
import org.jmrtd.lds.icao.DG11File
import java.util.concurrent.Executors
import org.bouncycastle.jce.provider.BouncyCastleProvider
import javax.crypto.Cipher
import javax.crypto.Mac
import java.security.Security
import java.security.MessageDigest
import javax.crypto.KeyAgreement

/** Local, user-initiated, read-only experimental ICAO identity document reader. */
class NationalIdNfcReader(private val activity: Activity) {
    private val handler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val adapter get() = NfcAdapter.getDefaultAdapter(activity)
    private var pending: MethodChannel.Result? = null
    private var liveMrzPending: MethodChannel.Result? = null
    private var liveMrzReturned = false
    private var liveMrzFields: Map<String, String>? = null
    private var liveMrzError: String? = null
    private var generation = 0
    private var timeout: Runnable? = null
    private var reading = false
    private var privacyEnabled = false
    @Volatile private var activeTag: IsoDep? = null
    @Volatile private var scanStage = "IDLE"
    // Immutable snapshot: the NFC worker publishes only progress metadata.
    private data class ReadProgress(val percent: Int = 0, val checked: Int = 0,
        val total: Int = 0, val read: Int = 0)
    @Volatile private var readProgress = ReadProgress()

    private fun advanceProgress(percent: Int) {
        val current = readProgress
        readProgress = current.copy(percent = maxOf(current.percent, percent.coerceIn(0, 100)))
    }

    private fun groupProgress(checked: Int, total: Int, read: Int) {
        // After the index is available, advance only on completed file operations.
        // This is stage-based progress, not a byte count or a time prediction.
        val percent = if (total > 0) 45 + 48 * checked / total else 45
        readProgress = ReadProgress(maxOf(readProgress.percent, percent.coerceAtMost(93)), checked, total, read)
    }

    private fun progressFields(): Map<String, String> {
        val p = readProgress
        return mapOf("progressPercent" to p.percent.toString(),
            "groupsChecked" to p.checked.toString(), "groupsPlanned" to p.total.toString(),
            "groupsRead" to p.read.toString())
    }
    private var scanMode = ""
    private var tagTechnologies = ""
    private var presenceDelayMs = 3000
    private var ownsKeepAwake = false
    private var dispatchMode = "READER"
    private var requestedTimeoutMs = 10000
    private var foregroundEnabled = false
    private var resumed = false
    private var tagCallback: ((Tag) -> Unit)? = null
    private var queuedTag: Tag? = null
    // Android briefly pauses and resumes the activity when delivering NFC intents.
    // Cancel a session if that transition does not return to the foreground.
    private val pauseCancellation = Runnable { if (!resumed) cancel("CANCELLED") }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "availability" -> result.success(
                when {
                    adapter == null -> "unsupported"
                    adapter?.isEnabled != true -> "disabled"
                    else -> "enabled"
                }
            )
            "enter" -> {
                privacyEnabled = true
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                result.success(null)
            }
            "leave" -> {
                cancel("CANCELLED")
                cancelLiveMrz()
                privacyEnabled = false
                activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                result.success(null)
            }
            "cancel" -> {
                cancel("CANCELLED")
                result.success(null)
            }
            "scanLiveMrz" -> startLiveMrz(result)
            "scanProgress" -> result.success(progressFields() +
                ("stage" to if (pending != null) scanStage else "IDLE"))
            "recognizeMrzImage" -> recognizeMrzImage(call, result)
            "read", "readDirect", "testConnection" -> {
                val linkOnly = call.method == "testConnection"
                val direct = call.method != "read"
                val fatherOnly = !direct && call.argument<Boolean>("fatherOnly") == true
                val authChoice = if (direct) "NONE" else when (call.argument<String>("authChoice")) {
                    "BAC" -> "BAC"
                    "CAN" -> "CAN"
                    else -> "PACE"
                }
                val document = call.argument<String>("document") ?: ""
                val birth = call.argument<String>("birth") ?: ""
                val expiry = call.argument<String>("expiry") ?: ""
                val can = call.argument<String>("can") ?: ""
                val validMrz = document.matches(Regex("[A-Z0-9<]{9}")) &&
                    birth.matches(Regex("[0-9]{6}")) && expiry.matches(Regex("[0-9]{6}"))
                val validAccess = direct || if (authChoice == "CAN") can.matches(Regex("[0-9]{6}")) else validMrz
                if (!privacyEnabled || !validAccess) {
                    result.error(if (authChoice == "CAN") "INVALID_CAN" else "INVALID_MRZ", "Invalid access fields.", null)
                    return
                }
                val nfc = adapter
                if (nfc == null || !nfc.isEnabled) {
                    result.error("NFC_OFF", "NFC unavailable.", null)
                    return
                }
                if (!resumed) {
                    result.error("NFC_NOT_RESUMED", "The app is not in the foreground.", null)
                    return
                }
                if (pending != null || reading || liveMrzPending != null) {
                    result.error("BUSY", "A scan is already active.", null)
                    return
                }
                presenceDelayMs = (call.argument<Int>("presenceDelayMs") ?: 3000).let {
                    if (it in listOf(125, 500, 1000, 3000, 5000)) it else 3000
                }
                dispatchMode = if (call.argument<String>("dispatchMode") == "FOREGROUND") "FOREGROUND" else "READER"
                requestedTimeoutMs = (call.argument<Int>("transceiveTimeoutMs") ?: 10000).let {
                    if (it in listOf(10000, 12000, 15000)) it else 10000
                }
                val session = ++generation
                pending = result
                scanMode = if (linkOnly) "LINK_ONLY" else if (direct) "DIRECT" else if (authChoice == "CAN") "CAN" else "MRZ"
                readProgress = ReadProgress()
                scanStage = "WAITING_FOR_TAG"
                tagTechnologies = ""
                ownsKeepAwake = activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON == 0
                if (ownsKeepAwake) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                val extras = Bundle().apply {
                    putInt(NfcAdapter.EXTRA_READER_PRESENCE_CHECK_DELAY, presenceDelayMs)
                }
                // Wait indefinitely for a card while the user remains on this screen.
                // The operation timeout starts only after a compatible tag is detected.
                try {
                    val acceptTag: (Tag) -> Unit = { tag ->
                        handler.post {
                            if (session == generation && pending != null && !reading) {
                                scanStage = "TAG_DETECTED"
                                tagTechnologies = tag.techList.joinToString(", ") { it.substringAfterLast('.') }
                                val iso = IsoDep.get(tag)
                                if (iso == null) {
                                    // Ignore unrelated tags and keep listening.
                                    scanStage = "WAITING_FOR_TAG"
                                } else {
                                    reading = true
                                    advanceProgress(5)
                                    activeTag = iso
                                    timeout = Runnable { if (session == generation) cancel("TIMEOUT") }
                                    handler.postDelayed(timeout!!, if (direct || linkOnly) 45000L else 180000L)
                                    executor.execute {
                                        try {
                                            val data = readDocument(iso, document, birth, expiry, direct, linkOnly, authChoice, can, fatherOnly)
                                            handler.post {
                                                reading = false
                                                activeTag = null
                                                if (session == generation && pending != null) {
                                                    val callback = pending
                                                    resetSession()
                                                    callback?.success(data)
                                                }
                                            }
                                        } catch (_: Exception) {
                                            handler.post {
                                                reading = false
                                                activeTag = null
                                                if (session == generation) cancel(if (direct) "DIRECT_READ_FAILED" else "READ_FAILED")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    tagCallback = acceptTag
                    if (dispatchMode == "FOREGROUND") {
                        enableForeground()
                    } else {
                        nfc.enableReaderMode(activity, { tag -> acceptTag(tag) }, NfcAdapter.FLAG_READER_NFC_A or
                            NfcAdapter.FLAG_READER_NFC_B or NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK, extras)
                    }
                } catch (_: Exception) {
                    cancel("NFC_START_FAILED")
                }
            }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun startLiveMrz(result: MethodChannel.Result) {
        if (!privacyEnabled || !resumed || pending != null || reading || liveMrzPending != null) {
            result.error("BUSY", "Live MRZ scanner unavailable.", null)
            return
        }
        liveMrzPending = result
        liveMrzReturned = false
        liveMrzFields = null
        liveMrzError = null
        try {
            activity.startActivityForResult(Intent(activity, LiveMrzActivity::class.java), 6118)
        } catch (_: Exception) {
            liveMrzError = "CAMERA_START_FAILED"
            liveMrzReturned = true
            deliverLiveMrz()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 6118 || liveMrzPending == null) return
        if (resultCode == Activity.RESULT_OK) {
            val document = data?.getStringExtra("document").orEmpty()
            val birth = data?.getStringExtra("birth").orEmpty()
            val expiry = data?.getStringExtra("expiry").orEmpty()
            val checks = data?.getStringExtra("checks").orEmpty()
            if (document.matches(Regex("[A-Z0-9<]{9}")) &&
                birth.matches(Regex("[0-9]{6}")) && expiry.matches(Regex("[0-9]{6}")) &&
                checks in listOf("3", "4")) {
                liveMrzFields = mapOf("document" to document, "birth" to birth, "expiry" to expiry, "checks" to checks)
            } else liveMrzError = "INVALID_MRZ"
        } else {
            liveMrzError = when (data?.getStringExtra("errorCode")) {
                "CAMERA_PERMISSION" -> "CAMERA_PERMISSION"
                "CAMERA_START_FAILED" -> "CAMERA_START_FAILED"
                "OCR_ENGINE_FAILED" -> "OCR_ENGINE_FAILED"
                else -> "OCR_CANCELLED"
            }
        }
        liveMrzReturned = true
        // The result is usually delivered before onResume. Never start NFC yet.
        handler.post { deliverLiveMrz() }
    }

    private fun deliverLiveMrz() {
        val callback = liveMrzPending ?: return
        if (!resumed || !liveMrzReturned) return
        val fields = liveMrzFields
        val error = liveMrzError
        liveMrzPending = null
        liveMrzReturned = false
        liveMrzFields = null
        liveMrzError = null
        if (!privacyEnabled) callback.error("OCR_CANCELLED", "Scanner closed.", null)
        else if (fields != null) callback.success(fields)
        else callback.error(error ?: "OCR_CANCELLED", "MRZ scan did not finish.", null)
    }

    @Suppress("DEPRECATION")
    private fun cancelLiveMrz() {
        val callback = liveMrzPending ?: return
        liveMrzPending = null
        liveMrzReturned = false
        liveMrzFields = null
        liveMrzError = null
        try { activity.finishActivity(6118) } catch (_: Exception) {}
        callback.error("OCR_CANCELLED", "Scanner closed.", null)
    }

    // OCR accepts only the app's temporary camera cache. Never log the image or OCR text.
    private fun recognizeMrzImage(call: MethodCall, result: MethodChannel.Result) {
        if (!privacyEnabled || pending != null || reading) {
            result.error("BUSY", "OCR unavailable.", null)
            return
        }
        try {
            val file = File(call.argument<String>("path") ?: "").canonicalFile
            val roots = listOfNotNull(activity.cacheDir, activity.externalCacheDir)
            val allowed = roots.any { file.path.startsWith(it.canonicalPath + File.separator) }
            if (!allowed || !file.isFile || file.length() !in 1L..20_000_000L) {
                result.error("OCR_IMAGE_INVALID", "Invalid temporary image.", null)
                return
            }
            val image = InputImage.fromFilePath(activity, Uri.fromFile(file))
            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            try {
                recognizer.process(image)
                    .addOnSuccessListener { value ->
                        if (privacyEnabled) result.success(value.text)
                        else result.error("CANCELLED", "OCR screen closed.", null)
                    }
                    .addOnFailureListener {
                        result.error("OCR_FAILED", "Text recognition failed.", null)
                    }
                    .addOnCompleteListener { recognizer.close() }
            } catch (_: Exception) {
                recognizer.close()
                result.error("OCR_FAILED", "Text recognition failed.", null)
            }
        } catch (_: Exception) {
            result.error("OCR_FAILED", "Text recognition failed.", null)
        }
    }

    private fun enableForeground() {
        if (foregroundEnabled) return
        val nfc = adapter ?: throw IllegalStateException("NFC unavailable")
        val intent = Intent(activity, activity.javaClass)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        val dispatchIntent = PendingIntent.getActivity(activity, 6117, intent, flags)
        nfc.enableForegroundDispatch(activity, dispatchIntent, null, arrayOf(arrayOf(IsoDep::class.java.name)))
        foregroundEnabled = true
    }

    private fun disableForeground() {
        if (!foregroundEnabled) return
        foregroundEnabled = false
        try { adapter?.disableForegroundDispatch(activity) } catch (_: Exception) {}
    }

    fun onResume() {
        resumed = true
        handler.removeCallbacks(pauseCancellation)
        handler.post { deliverLiveMrz() }
        if (dispatchMode != "FOREGROUND" || pending == null) return
        try {
            enableForeground()
            val tag = queuedTag
            queuedTag = null
            if (tag != null && !reading) tagCallback?.invoke(tag)
        } catch (_: Exception) {
            cancel("NFC_START_FAILED")
        }
    }

    fun onPause() {
        resumed = false
        if (dispatchMode == "FOREGROUND" && pending != null) {
            disableForeground()
            handler.removeCallbacks(pauseCancellation)
            handler.postDelayed(pauseCancellation, 750)
        } else {
            cancel()
        }
    }

    fun onStop() {
        cancel()
    }

    @Suppress("DEPRECATION")
    fun onNewIntent(intent: Intent) {
        if (!privacyEnabled || pending == null || reading || dispatchMode != "FOREGROUND" ||
            intent.action != NfcAdapter.ACTION_TECH_DISCOVERED) return
        val tag = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(NfcAdapter.EXTRA_TAG, Tag::class.java)
        } else {
            intent.getParcelableExtra<Tag>(NfcAdapter.EXTRA_TAG)
        } ?: return
        if (IsoDep.get(tag) == null) return
        // Never start from an old intent, and never keep credentials in intent extras.
        if (resumed) tagCallback?.invoke(tag) else queuedTag = tag
    }

    private fun resetSession() {
        generation++
        timeout?.let { handler.removeCallbacks(it) }
        timeout = null
        pending = null
        tagCallback = null
        queuedTag = null
        handler.removeCallbacks(pauseCancellation)
        if (ownsKeepAwake) activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        ownsKeepAwake = false
        if (dispatchMode == "FOREGROUND") disableForeground()
        else try { adapter?.disableReaderMode(activity) } catch (_: Exception) {}
    }

    fun cancel(code: String = "CANCELLED") {
        val callback = pending
        if (callback != null) {
            resetSession()
            callback.error(code, "NFC scan did not complete.", mapOf(
                "mode" to scanMode,
                "stage" to scanStage,
                "technologies" to tagTechnologies,
                "presenceDelayMs" to if (dispatchMode == "READER") presenceDelayMs.toString() else "SYSTEM_DEFAULT",
                "dispatchMode" to dispatchMode,
                "outcome" to code
            ) + progressFields())
        }
        try { activeTag?.close() } catch (_: Exception) {}
    }

    fun destroy() {
        cancel()
        cancelLiveMrz()
        executor.shutdownNow()
    }

    // Do not expose exception messages, card identifiers, keys, or raw APDU data.
    private fun errorType(e: Exception): String = e.javaClass.simpleName

    private fun readDocument(iso: IsoDep, document: String, birth: String, expiry: String, direct: Boolean, linkOnly: Boolean, authChoice: String, can: String, fatherOnly: Boolean): Map<String, String> {
        val data = linkedMapOf(
            "mode" to if (linkOnly) "LINK_ONLY" else if (direct) "DIRECT" else if (authChoice == "CAN") "CAN" else "MRZ",
            "chipDetected" to "YES",
            "technologies" to tagTechnologies,
            "authentication" to "NOT_COMPLETED",
            "authChoice" to authChoice,
            "presenceDelayMs" to if (dispatchMode == "READER") presenceDelayMs.toString() else "SYSTEM_DEFAULT",
            "dispatchMode" to dispatchMode,
            "requestedTimeoutMs" to requestedTimeoutMs.toString()
        )
        val started = SystemClock.elapsedRealtime()
        data["androidApi"] = Build.VERSION.SDK_INT.toString()
        data["androidRelease"] = Build.VERSION.RELEASE
        data["deviceModel"] = Build.MANUFACTURER + " " + Build.MODEL
        data["jmrtdVersion"] = "0.7.31 (declared)"
        data["scubaVersion"] = "0.0.23 (declared)"
        data["bcDependency"] = "1.69 (declared)"
        data["registeredBcClass"] = Security.getProvider("BC")?.javaClass?.name ?: "NONE"
        if (!linkOnly) {
            for (n in 1..16) data["dg$n"] = "NOT_TESTED"
            data["nationalNumberStatus"] = "NOT_TESTED"
            data["motherNameStatus"] = "NOT_MAPPED"
            data["maternalGrandfatherNameStatus"] = "NOT_MAPPED"
            data["motherAndFatherNameStatus"] = "NOT_MAPPED"
        }
        var service: PassportService? = null
        try {
            // Connect immediately, before the relatively slow crypto/provider checks.
            // This also preserves Android's original connection exception.
            scanStage = "OPEN_ANDROID_ISODEP"
            iso.connect()
            if (!iso.isConnected) throw java.io.IOException("NFC connection unavailable")
            data["connection"] = "OK"
            data["isoDepConnected"] = "true"
            advanceProgress(if (linkOnly) 70 else 12)
            scanStage = "CHECK_ISODEP_CAPABILITIES"
            data["maxTransceiveBytes"] = runCatching { iso.maxTransceiveLength.toString() }.getOrDefault("UNKNOWN")
            data["extendedApdu"] = runCatching { iso.isExtendedLengthApduSupported.toString() }.getOrDefault("UNKNOWN")
            data["defaultTimeoutMs"] = runCatching { iso.timeout.toString() }.getOrDefault("UNKNOWN")
            if (linkOnly) {
                // Independent Android hardware test: no APDUs or identity data.
                val connected = iso.isConnected
                data["connection"] = if (connected) "OK" else "NOT_CONNECTED"
                data["outcome"] = if (connected) "LINK_OK" else "READ_FAILED"
                data["stage"] = if (connected) "COMPLETE" else scanStage
                return data
            }
            // Explicit construction avoids SCUBA's reflective factory in R8 builds.
            scanStage = "CREATE_CARD_SERVICE"
            val cardService = IsoDepCardService(iso)
            scanStage = "CREATE_PASSPORT_SERVICE"
            val reader = PassportService(
                cardService,
                PassportService.NORMAL_MAX_TRANCEIVE_LENGTH,
                PassportService.DEFAULT_MAX_BLOCKSIZE,
                false, true
            )
            service = reader
            scanStage = "OPEN_NFC_CONNECTION"
            // SCUBA reuses an already connected IsoDep session.
            reader.open()
            data["connection"] = if (iso.isConnected) "OK" else "LOST"
            data["isoDepConnected"] = iso.isConnected.toString()
            scanStage = "CONFIGURE_TIMEOUT"
            try {
                iso.timeout = requestedTimeoutMs
            } catch (_: IllegalArgumentException) {
                // Retain Android's default if the controller rejects this timeout.
            }
            data["effectiveTimeoutMs"] = runCatching { iso.timeout.toString() }.getOrDefault("UNKNOWN")
            advanceProgress(18)

            data["cardAccessStartMs"] = (SystemClock.elapsedRealtime() - started).toString()
            scanStage = "READ_CARD_ACCESS"
            // A user-selected BAC session starts fresh, with the normal applet selection.
            // Do not auto-downgrade or retry after any authentication rejection.
            val paceInfos = if (authChoice == "BAC") {
                data["cardAccess"] = "SKIPPED_FOR_EXPLICIT_BAC"
                emptyList<PACEInfo>()
            } else try {
                val infos = reader.getInputStream(PassportService.EF_CARD_ACCESS).use {
                    CardAccessFile(it).securityInfos.filterIsInstance<PACEInfo>()
                }
                data["cardAccess"] = "OK"
                data["paceAdvertised"] = if (infos.isNotEmpty()) "YES" else "NO"
                data["paceCount"] = infos.size.toString()
                data["paceOids"] = infos.joinToString(", ") { it.objectIdentifier }
                data["paceParameters"] = infos.joinToString(", ") { it.parameterId.toString() }
                infos
            } catch (e: Exception) {
                data["cardAccess"] = "NOT_READ: " + errorType(e)
                data["paceAdvertised"] = "UNKNOWN"
                data["cardAccessCause"] = generateSequence<Throwable>(e) { it.cause }.take(6).joinToString(" -> ") { it.javaClass.simpleName }
                // Do not keep sending commands or attempt BAC on an uncertain/lost session.
                if (!direct || generateSequence<Throwable>(e) { it.cause }.take(6).any { it is TagLostException }) throw e
                emptyList<PACEInfo>()
            }

            advanceProgress(22)
            data["authenticationStartMs"] = (SystemClock.elapsedRealtime() - started).toString()
            if (direct) {
                scanStage = "SELECT_APPLET_DIRECT"
                reader.sendSelectApplet(false)
                data["authentication"] = "NONE"
            } else {
                if (authChoice == "PACE" || authChoice == "CAN") {
                    if (paceInfos.isEmpty()) {
                        scanStage = "PACE_NOT_ADVERTISED"
                        throw IllegalStateException("No advertised PACE parameters")
                    }
                    scanStage = "PACE_AUTHENTICATION"
                    val info = paceInfos.first()
                    val paceKey = if (authChoice == "CAN") PACEKeySpec.createCANKey(can)
                        else PACEKeySpec.createMRZKey(BACKey(document, birth, expiry))
                    reader.doPACE(paceKey, info.objectIdentifier,
                        PACEInfo.toParameterSpec(info.parameterId), info.parameterId)
                    data["authentication"] = if (authChoice == "CAN") "PACE_CAN" else "PACE"
                    scanStage = "SELECT_APPLET_AFTER_PACE"
                    reader.sendSelectApplet(true)
                } else {
                    scanStage = "SELECT_APPLET_BEFORE_BAC"
                    reader.sendSelectApplet(false)
                    scanStage = "BAC_AUTHENTICATION"
                    reader.doBAC(BACKey(document, birth, expiry))
                    data["authentication"] = "BAC"
                }
            }

            advanceProgress(if (direct) 55 else 32)
            scanStage = "READ_DG1"
            try {
                val mrz = reader.getInputStream(PassportService.EF_DG1).use { DG1File(it).mrzInfo }
                data["dg1"] = "OK"
                data["firstName"] = mrz.secondaryIdentifier.replace('<', ' ').trim()
                data["lastName"] = mrz.primaryIdentifier.replace('<', ' ').trim()
                data["gender"] = mrz.gender.name
                data["birth"] = mrz.dateOfBirth
                data["expiry"] = mrz.dateOfExpiry
                data["document"] = mrz.documentNumber
                data["nationality"] = mrz.nationality
                data["issuer"] = mrz.issuingState
                // Iraqi TD1: the nine-character document/access number is distinct
                // from the twelve-digit national number in optional data 1.
                if (mrz.issuingState == "IRQ" && mrz.documentCode.startsWith("I")) {
                    val number = iraqiNationalNumber(mrz.optionalData1)
                    data["nationalNumberStatus"] = if (number == null) "DG1_NOT_FOUND_OR_INVALID" else "OK"
                    if (number != null) {
                        data["nationalNumber"] = number
                        data["nationalNumberSource"] = "DG1_OPTIONAL_DATA1"
                    }
                } else data["nationalNumberStatus"] = "NOT_IRAQI_ID"
            } catch (e: Exception) {
                data["dg1"] = fileStatus(e)
                if (direct || mustStopFileReads(e)) throw e
            }

            advanceProgress(if (direct) 93 else 36)
            // Do not probe other files in an unauthenticated session.
            if (direct) {
                data["outcome"] = "IDENTITY_READ"
                data["stage"] = "COMPLETE"
                return data
            }
            // Inventory advertised files, not private file contents or biometric templates.
            // EF.COM tags correspond to standard LDS1 data groups.
            val tags = listOf(0x61, 0x75, 0x63, 0x76, 0x65, 0x66, 0x67, 0x68,
                0x69, 0x6A, 0x6B, 0x6C, 0x6D, 0x6E, 0x6F, 0x70)
            val advertised = sortedSetOf<Int>()
            var indexAvailable = false
            scanStage = "READ_COM"
            try {
                val raw = reader.getInputStream(PassportService.EF_COM).use { readBounded(it, 65536) }
                try {
                    val com = COMFile(ByteArrayInputStream(raw))
                    com.tagList.forEach { tag ->
                        val n = tags.indexOf(tag) + 1
                        if (n > 0) advertised.add(n)
                    }
                    data["com"] = "OK"
                    data["comGroups"] = advertised.joinToString(",")
                    indexAvailable = true
                } catch (e: Exception) {
                    data["com"] = "PARSE_FAILED: " + errorType(e)
                }
            } catch (e: Exception) {
                data["com"] = fileStatus(e)
                if (mustStopFileReads(e)) throw e
            }
            advanceProgress(40)
            scanStage = "READ_SOD"
            try {
                val raw = reader.getInputStream(PassportService.EF_SOD).use { readBounded(it, 1048576) }
                try {
                    val sod = SODFile(ByteArrayInputStream(raw))
                    val listed = sod.dataGroupHashes.keys.filter { it in 1..16 }.sorted()
                    advertised.addAll(listed)
                    data["sod"] = "OK"
                    data["sodGroups"] = listed.joinToString(",")
                    indexAvailable = true
                } catch (e: Exception) {
                    data["sod"] = "PARSE_FAILED: " + errorType(e)
                }
            } catch (e: Exception) {
                data["sod"] = fileStatus(e)
                if (mustStopFileReads(e)) throw e
            }
            if (data["dg1"] == "OK") advertised.add(1)
            data["advertisedGroups"] = advertised.joinToString(",")
            data["groupIndex"] = if (indexAvailable) "AVAILABLE" else "UNAVAILABLE"
            data["authenticityVerified"] = "NO"
            for (n in 2..16) {
                data["dg$n"] = when {
                    n == 3 || n == 4 -> if (n in advertised) "ADVERTISED_PROTECTED_NOT_TESTED"
                        else if (indexAvailable) "NOT_LISTED_NOT_TESTED" else "UNKNOWN_NOT_TESTED"
                    indexAvailable && n !in advertised -> "NOT_LISTED_NOT_TESTED"
                    else -> "NOT_TESTED"
                }
            }

            // Prioritize relevant identity fields and the portrait.
            // Inspect DG11 and DG13 text locally; other ordinary groups are tested
            // within a size limit without exposing their contents.
            var portrait: ByteArray? = null
            val planned = (if (fatherOnly) listOf(11) else listOf(11, 2) + (5..16).filter { it != 11 })
                .filter { !indexAvailable || it in advertised }
            val total = 1 + planned.size // DG1 plus ordinary planned groups only.
            var checked = 1
            var successful = if (data["dg1"] == "OK") 1 else 0
            groupProgress(checked, total, successful)
            for (n in planned) {
                scanStage = "READ_DG$n"
                try {
                    val raw = reader.getInputStream((0x0100 + n).toShort()).use {
                        readBounded(it, if (n == 2) 8 * 1024 * 1024 else 1024 * 1024)
                    }
                    data["dg$n"] = "OK"
                    if (n == 11) {
                        if (!fatherOnly && !direct && data["issuer"] == "IRQ") IraqiNameFields.inspect(raw, 11, data)
                        try {
                            val dg11 = DG11File(ByteArrayInputStream(raw))
                            // Only the explicit personal-number field is a fallback; never
                            // search arbitrary fields for digit sequences or infer a number.
                            if (data["issuer"] == "IRQ" && data["nationalNumberStatus"] != "NOT_IRAQI_ID") {
                                val other = iraqiNationalNumber(dg11.personalNumber)
                                if (other != null) {
                                    val primary = data["nationalNumber"]
                                    if (primary == null) {
                                        data["nationalNumber"] = other
                                        data["nationalNumberSource"] = "DG11_PERSONAL_NUMBER"
                                        data["nationalNumberStatus"] = "OK"
                                    } else if (primary == other) {
                                        data["nationalNumberSource"] = "DG1_AND_DG11"
                                    } else {
                                        // Do not populate a potentially wrong identifier.
                                        data.remove("nationalNumber")
                                        data.remove("nationalNumberSource")
                                        data["nationalNumberStatus"] = "SOURCE_CONFLICT"
                                    }
                                }
                            }
                            dg11.nameOfHolder?.takeIf { it.isNotBlank() }?.let {
                                data["fullName"] = it.replace('<', ' ').trim()
                            }
                            dg11.placeOfBirth?.takeIf { it.isNotEmpty() }?.let {
                                data["placeOfBirth"] = it.joinToString(" ").replace('<', ' ').trim()
                            }
                        } catch (e: Exception) {
                            data["dg11Parse"] = "FAILED: " + errorType(e)
                        }
                    } else if (n == 13) {
                        if (!direct && data["issuer"] == "IRQ") IraqiNameFields.inspect(raw, 13, data)
                    } else if (n == 2) {
                        portrait = raw
                    }
                } catch (e: Exception) {
                    data["dg$n"] = fileStatus(e)
                    if (mustStopFileReads(e)) {
                        // Preserve the portrait from successful earlier reads, even if a later
                        // optional group failed. Decoding is local, with no further NFC requests.
                        portrait?.let { appendPortrait(it, data) }
                        throw e
                    }
                }
                checked++
                if (data["dg$n"] == "OK") successful++
                groupProgress(checked, total, successful)
            }
            scanStage = "FINALIZE_RESULT"
            advanceProgress(96)
            portrait?.let { appendPortrait(it, data) }
            data["outcome"] = if (data["dg1"] == "OK") "IDENTITY_READ" else "IDENTITY_PARTIAL"
            data["stage"] = "COMPLETE"
        } catch (e: Exception) {
            data["outcome"] = "READ_FAILED"
            data["stage"] = scanStage
            data["errorType"] = errorType(e)
            val statusWords = generateSequence<Throwable>(e) { it.cause }
                .take(6).filterIsInstance<CardServiceException>().map { it.sw }
                .filter { it in 0x6000..0xFFFF }.distinct()
                .joinToString(", ") { String.format(java.util.Locale.ROOT, "%04X", it) }
            if (statusWords.isNotEmpty()) data["statusWords"] = statusWords
            data["connectedAtFailure"] = runCatching { iso.isConnected.toString() }.getOrDefault("UNKNOWN")
            val lost = generateSequence<Throwable>(e) { it.cause }.take(6).any { it is TagLostException }
            data["tagLost"] = lost.toString()
            if (lost) data["outcome"] = "TAG_LOST"
            val failedGroup = scanStage.removePrefix("READ_DG").toIntOrNull()
            if (failedGroup != null && failedGroup in 1..16 && data["dg$failedGroup"] == "NOT_TESTED") {
                data["dg$failedGroup"] = fileStatus(e)
            }
            if (data["dg1"] == "OK") data["outcome"] = "IDENTITY_PARTIAL"
            if (scanStage == "OPEN_ANDROID_ISODEP" || scanStage == "OPEN_NFC_CONNECTION") {
                data["connection"] = "FAILED"
                data["isoDepConnected"] = runCatching { iso.isConnected.toString() }.getOrDefault("UNKNOWN")
            }
            // Only report exception class and code locations, never messages or chip data.
            data["errorCauseTypes"] = generateSequence<Throwable>(e) { it.cause }
                .take(6).joinToString(" -> ") { it.javaClass.name }
            data["errorFrames"] = generateSequence<Throwable>(e) { it.cause }
                .take(4).flatMap { it.stackTrace.asSequence().take(4) }
                .joinToString(" | ") { "${it.className}.${it.methodName}:${it.lineNumber}" }
        } finally {
            data["elapsedMs"] = (SystemClock.elapsedRealtime() - started).toString()
            try { service?.close() } catch (_: Exception) {}
            try { iso.close() } catch (_: Exception) {}
            if (data["stage"] == "COMPLETE") {
                scanStage = "FINALIZE_RESULT"
                advanceProgress(98)
            }
            // Crypto self-tests are diagnostic only. Run after RF work, not during it.
            if (!linkOnly) {
                try { appendCryptoDiagnostics(data) } catch (e: Exception) {
                    data["cryptoDiagnosticError"] = errorType(e)
                }
            }
            if (data["stage"] == "COMPLETE" &&
                data["outcome"] in listOf("LINK_OK", "IDENTITY_READ")) {
                advanceProgress(100)
            }
            data.putAll(progressFields())
        }
        return data
    }

    // Strip only standard MRZ padding. Keep the identifier a string (including
    // leading zeros); never convert it to a numeric type or log its value.
    private fun iraqiNationalNumber(value: String?): String? {
        val text = value?.trim()?.trimEnd('<', ' ') ?: return null
        return text.takeIf { it.matches(Regex("[0-9]{12}")) }
    }

    private class ReadLimitException : IOException()

    private fun readBounded(input: InputStream, limit: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(4096)
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            if (n == 0) throw IOException("Empty read")
            if (out.size() + n > limit) throw ReadLimitException()
            out.write(buffer, 0, n)
        }
        return out.toByteArray()
    }

    private fun fileStatus(e: Exception): String {
        val causes = generateSequence<Throwable>(e) { it.cause }.take(6).toList()
        if (causes.any { it is TagLostException }) return "TAG_LOST"
        if (causes.any { it is ReadLimitException }) return "SIZE_LIMIT"
        val sw = causes.filterIsInstance<CardServiceException>().map { it.sw }
            .firstOrNull { it in 0x6000..0xFFFF && it != 0x9000 }
        return when (sw) {
            0x6982, 0x6985 -> "ACCESS_DENIED"
            0x6A82 -> "FILE_NOT_FOUND"
            null -> "NOT_READ: " + errorType(e)
            else -> "NOT_READ_SW_" + String.format(java.util.Locale.ROOT, "%04X", sw)
        }
    }

    private fun mustStopFileReads(e: Exception): Boolean {
        // Only continue on explicit, ordinary file-level denial/not-found.
        // On uncertain RF or secure-messaging errors, stop the session.
        return fileStatus(e) !in listOf("ACCESS_DENIED", "FILE_NOT_FOUND")
    }

    private fun appendPortrait(raw: ByteArray, data: MutableMap<String, String>) {
        try {
            val dg2 = DG2File(ByteArrayInputStream(raw))
            val image = dg2.faceInfos.flatMap { it.faceImageInfos }.firstOrNull()
            if (image == null) {
                data["faceImageStatus"] = "NO_IMAGE"
                return
            }
            data["faceImageFormat"] = when (image.mimeType.lowercase(java.util.Locale.ROOT)) {
                "image/jpeg" -> "JPEG"
                "image/jp2", "image/jpeg2000" -> "JPEG2000"
                else -> "OTHER"
            }
            val bytes = image.imageInputStream.use { readBounded(it, 8 * 1024 * 1024) }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                data["faceImageStatus"] = "UNSUPPORTED_IMAGE_FORMAT"
                return
            }
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 1024) sample *= 2
            val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size,
                BitmapFactory.Options().apply { inSampleSize = sample })
            if (bitmap == null) {
                data["faceImageStatus"] = "DECODE_FAILED"
                return
            }
            try {
                val out = ByteArrayOutputStream()
                if (bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out)) {
                    data["faceImageBase64"] = Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
                    data["faceImageStatus"] = "OK"
                } else data["faceImageStatus"] = "ENCODE_FAILED"
            } finally { bitmap.recycle() }
        } catch (e: Exception) {
            data["faceImageStatus"] = "FAILED: " + errorType(e)
        }
    }

    private fun appendCryptoDiagnostics(data: MutableMap<String, String>) {
            // Verify the bundled provider without replacing Android's global providers.
            val provider = BouncyCastleProvider()
            data["cryptoProvider"] = provider.name
            data["bundledBcClass"] = provider.javaClass.name
            data["cryptoProviderVersion"] = provider.version.toString()
            data["cryptoAes"] = runCatching { Cipher.getInstance("AES/CBC/NoPadding", provider); "OK" }.getOrElse { "FAILED: " + it.javaClass.simpleName }
            data["cryptoSha1"] = runCatching { MessageDigest.getInstance("SHA-1", provider); "OK" }.getOrElse { "FAILED: " + it.javaClass.simpleName }
            data["cryptoEcdh"] = runCatching { KeyAgreement.getInstance("ECDH", provider); "OK" }.getOrElse { "FAILED: " + it.javaClass.simpleName }
            data["registeredBcMac"] = runCatching { Mac.getInstance("ISO9797Alg3Mac", "BC"); "OK" }.getOrElse { "FAILED: " + it.javaClass.simpleName }
            try {
                Mac.getInstance("ISO9797Alg3Mac", provider)
                data["cryptoMac"] = "OK"
            } catch (e: Exception) {
                data["cryptoMac"] = "FAILED: " + errorType(e)
            }
            try {
                Cipher.getInstance("DESede/CBC/NoPadding", provider)
                data["cryptoCipher"] = "OK"
            } catch (e: Exception) {
                data["cryptoCipher"] = "FAILED: " + errorType(e)
            }
    }
}
