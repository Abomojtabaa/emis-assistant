package iq.moedu.emis.emis_app

import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.util.Locale

/** Bounded inspection of already authenticated, ordinary LDS text fields.
 * Unknown national tags are never assigned a family relationship by position.
 */
internal object IraqiNameFields {
    private data class Leaf(val path: String, val tag: String, val start: Int, val end: Int)
    private val arabic = Regex("[\\u0621-\\u063A\\u0641-\\u064A\\u066E-\\u06D3\\u0750-\\u077F\\u08A0-\\u08FF]")
    private val motherLabel = Regex("^(?:اسم\\s+الأم|اسم\\s+الام|اسم\\s+الوالدة)\\s*[:：=]\\s*(.+)$")
    private val maternalGrandfatherLabel = Regex("^(?:اسم\\s+والد\\s+الأم|اسم\\s+والد\\s+الام|اسم\\s+أب\\s+الأم|اسم\\s+اب\\s+الام|اسم\\s+الجد\\s+للأم)\\s*[:：=]\\s*(.+)$")
    private val maternalFullLabel = Regex("^(?:اسم\\s+الأم\\s+ووالدها|اسم\\s+الام\\s+ووالدها|اسم\\s+الأم\\s+الثنائي|اسم\\s+الام\\s+الثنائي)\\s*[:：=]\\s*(.+)$")

    fun inspect(raw: ByteArray, group: Int, result: MutableMap<String, String>) {
        if (group != 11 && group != 13) return
        val prefix = "dg$group"
        try {
            require(raw.size in 2..1_048_576)
            val leaves = mutableListOf<Leaf>()
            var nodes = 0
            fun walk(start: Int, end: Int, parent: String, depth: Int) {
                require(depth <= 10)
                var i = start
                val counts = mutableMapOf<String, Int>()
                while (i < end) {
                    require(++nodes <= 512)
                    val tagStart = i
                    val first = raw[i++].toInt() and 255
                    require(first != 0 && first != 255)
                    if ((first and 31) == 31) {
                        var count = 0
                        do {
                            require(i < end && ++count <= 3)
                            val part = raw[i++].toInt() and 255
                        } while ((part and 128) != 0)
                    }
                    val tag = (tagStart until i).joinToString("") {
                        String.format(Locale.ROOT, "%02X", raw[it].toInt() and 255)
                    }
                    require(i < end)
                    val firstLength = raw[i++].toInt() and 255
                    var length = firstLength
                    if ((firstLength and 128) != 0) {
                        val n = firstLength and 127
                        require(n in 1..3 && i + n <= end)
                        length = 0
                        repeat(n) { length = (length shl 8) or (raw[i++].toInt() and 255) }
                    }
                    require(length >= 0 && length <= end - i)
                    val instance = (counts[tag] ?: 0) + 1
                    counts[tag] = instance
                    val path = if (parent.isEmpty()) "$tag#$instance" else "$parent/$tag#$instance"
                    val next = i + length
                    if ((first and 32) != 0) walk(i, next, path, depth + 1)
                    else leaves.add(Leaf(path, tag, i, next))
                    i = next
                }
            }

            val expected = if (group == 11) 0x6B else 0x6D
            require((raw[0].toInt() and 255) == expected)
            walk(0, raw.size, "", 0)
            result["${prefix}FieldLayout"] = leaves.take(80).joinToString(", ") {
                "${it.path}:${it.end - it.start}"
            }.ifEmpty { "NO_FIELDS" }

            val candidates = mutableListOf<Leaf>()
            for (leaf in leaves) {
                // DG11: the standardized other-name field is a candidate, not a maternal label.
                if (group == 11 && leaf.tag != "5F0F") continue
                // A tag list is metadata, not a text value.
                if (leaf.tag == "5C" || leaf.end - leaf.start !in 2..512) continue
                val text = decode(raw, leaf) ?: continue
                if (candidates.size >= 24) break
                candidates.add(leaf)
                val source = "DG$group/${leaf.path}"
                val mother = motherLabel.matchEntire(text)?.groupValues?.get(1)?.trim()
                val grandfather = maternalGrandfatherLabel.matchEntire(text)?.groupValues?.get(1)?.trim()
                val combined = maternalFullLabel.matchEntire(text)?.groupValues?.get(1)?.trim()
                when {
                    mother != null -> assign(result, "motherName", mother, source)
                    grandfather != null -> assign(result, "maternalGrandfatherName", grandfather, source)
                    combined != null -> assign(result, "motherAndFatherName", combined, source)
                    else -> result["nameCandidate.$source"] = text
                }
            }
            // Observed Iraqi TD1 profile: one other-name entry in DG11 was
            // confirmed by the user as the combined maternal name. ICAO 5F0F
            // is generally "other names", so this is a proposal, not proof.
            if (group == 11 && result["issuer"] == "IRQ" &&
                result["nationalNumberStatus"] == "OK" &&
                result["motherAndFatherNameStatus"] == "NOT_MAPPED") {
                val other = leaves.filter { it.tag == "5F0F" }.singleOrNull()
                val count = leaves.singleOrNull { it.path == "6B#1/A0#1/02#1" }
                if (other?.path == "6B#1/A0#1/5F0F#1" &&
                    count != null && count.end - count.start == 1 &&
                    raw[count.start].toInt() == 1) {
                    val source = "DG11/6B#1/A0#1/5F0F#1"
                    val name = result["nameCandidate.$source"]
                    if (name != null && isNameText(name)) {
                        result["motherAndFatherName"] = name
                        result["motherAndFatherNameSource"] = source
                        result["motherAndFatherNameStatus"] = "IRAQI_PROFILE_CANDIDATE"
                    }
                }
            }
            result["${prefix}NameCandidates"] = candidates.joinToString(", ") { it.path }.ifEmpty { "NONE" }
            result["${prefix}NameParse"] = "OK"
        } catch (_: Exception) {
            result["${prefix}NameParse"] = "UNRECOGNIZED_STRUCTURE"
        }
    }

    private fun assign(result: MutableMap<String, String>, key: String, value: String, source: String) {
        if (!isNameText(value)) return
        if (result["${key}Status"] == "SOURCE_CONFLICT") return
        val old = result[key]
        if (old != null && old != value) {
            result.remove(key)
            result.remove("${key}Source")
            result["${key}Status"] = "SOURCE_CONFLICT"
        } else {
            result[key] = value
            result["${key}Source"] = source
            result["${key}Status"] = "EXPLICIT_LABEL"
        }
    }

    private fun isNameText(text: String): Boolean {
        return text.length in 2..160 && arabic.containsMatchIn(text) &&
            text.all { c ->
                arabic.matches(c.toString()) ||
                    Character.getType(c) == Character.NON_SPACING_MARK.toInt() ||
                    c in " -،,.:：=()<>"
            }
    }

    private fun decode(raw: ByteArray, leaf: Leaf): String? {
        fun asText(charset: Charset): String? = try {
            val text = charset.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(raw, leaf.start, leaf.end - leaf.start))
                .toString().trim().trimEnd('\u0000', '<', ' ')
                .replace('<', ' ').replace(Regex("\\s+"), " ").trim()
            text.takeIf { isNameText(it) }
        } catch (_: Exception) { null }
        // UTF-8 is the ordinary LDS text encoding. Allow explicit BMPString/UTF-16
        // markers and conservative UTF-16 decoding for national fields.
        asText(Charsets.UTF_8)?.let { return it }
        if ((leaf.end - leaf.start) % 2 != 0) return null
        if (leaf.tag == "1E") return asText(Charsets.UTF_16BE)
        val first = raw[leaf.start].toInt() and 255
        val second = raw[leaf.start + 1].toInt() and 255
        if ((first == 0xFE && second == 0xFF) || (first == 0xFF && second == 0xFE)) {
            return asText(Charsets.UTF_16)
        }
        // Do not select arbitrarily between two plausible character encodings.
        return listOfNotNull(asText(Charsets.UTF_16BE), asText(Charsets.UTF_16LE)).distinct().singleOrNull()
    }
}
