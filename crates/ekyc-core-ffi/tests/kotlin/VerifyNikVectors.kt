import java.io.File
import kotlin.math.abs
import kotlin.system.exitProcess
import uniffi.ekyc_core_ffi.FfiGender
import uniffi.ekyc_core_ffi.FfiNikException
import uniffi.ekyc_core_ffi.FfiNikInfo
import uniffi.ekyc_core_ffi.computeQualityMetrics
import uniffi.ekyc_core_ffi.crossCheckNik
import uniffi.ekyc_core_ffi.parseNik
import uniffi.ekyc_core_ffi.parseNikWithRegions
import uniffi.ekyc_core_ffi.reasonCodeAsStr
import uniffi.ekyc_core_ffi.regionExists
import uniffi.ekyc_core_ffi.regionName

/** Minimal self-contained JSON parser so this harness needs zero JARs beyond JNA. */
private class MiniJson(private val src: String) {
    private var idx = 0

    fun parse(): Any? {
        skipWs()
        return parseValue()
    }

    private fun skipWs() {
        while (idx < src.length && src[idx].isWhitespace()) idx++
    }

    private fun parseValue(): Any? {
        skipWs()
        if (idx >= src.length) error("unexpected EOF")
        return when (src[idx]) {
            '{' -> parseObject()
            '[' -> parseArray()
            '"' -> parseString()
            't' -> { consume("true"); true }
            'f' -> { consume("false"); false }
            'n' -> { consume("null"); null }
            else -> parseNumber()
        }
    }

    private fun consume(lit: String) {
        if (!src.startsWith(lit, idx)) error("expected '$lit' at $idx")
        idx += lit.length
    }

    private fun parseObject(): Map<String, Any?> {
        val map = LinkedHashMap<String, Any?>()
        idx++ // '{'
        skipWs()
        if (src[idx] == '}') { idx++; return map }
        while (true) {
            skipWs()
            val key = parseString()
            skipWs()
            if (src[idx] != ':') error("expected ':' at $idx")
            idx++
            map[key] = parseValue()
            skipWs()
            when (src[idx]) {
                ',' -> idx++
                '}' -> { idx++; return map }
                else -> error("expected ',' or '}' at $idx")
            }
        }
    }

    private fun parseArray(): List<Any?> {
        val list = ArrayList<Any?>()
        idx++ // '['
        skipWs()
        if (src[idx] == ']') { idx++; return list }
        while (true) {
            list.add(parseValue())
            skipWs()
            when (src[idx]) {
                ',' -> idx++
                ']' -> { idx++; return list }
                else -> error("expected ',' or ']' at $idx")
            }
        }
    }

    private fun parseString(): String {
        if (src[idx] != '"') error("expected '\"' at $idx")
        idx++
        val sb = StringBuilder()
        while (idx < src.length) {
            val ch = src[idx++]
            when (ch) {
                '"' -> return sb.toString()
                '\\' -> {
                    val esc = src[idx++]
                    when (esc) {
                        '"', '\\', '/' -> sb.append(esc)
                        'b' -> sb.append('\b')
                        'f' -> sb.append('\u000c')
                        'n' -> sb.append('\n')
                        'r' -> sb.append('\r')
                        't' -> sb.append('\t')
                        'u' -> {
                            val hex = src.substring(idx, idx + 4)
                            idx += 4
                            sb.append(hex.toInt(16).toChar())
                        }
                        else -> error("invalid escape '\\$esc'")
                    }
                }
                else -> sb.append(ch)
            }
        }
        error("unterminated string")
    }

    private fun parseNumber(): Long {
        val start = idx
        if (src[idx] == '-') idx++
        while (idx < src.length && src[idx].isDigit()) idx++
        return src.substring(start, idx).toLong()
    }
}

private fun fail(message: String): Nothing {
    System.err.println("FAIL: $message")
    exitProcess(1)
}

private fun parseGender(raw: String?): FfiGender? = when (raw) {
    null -> null
    "male" -> FfiGender.MALE
    "female" -> FfiGender.FEMALE
    else -> fail("unknown gender '$raw'")
}

@Suppress("UNCHECKED_CAST")
private fun verifyParse(
    caseName: String,
    expected: Map<String, Any?>,
    context: String,
    run: () -> FfiNikInfo,
) {
    val status = expected["status"] as String
    try {
        val info = run()
        if (status != "ok") {
            fail("$context case '$caseName' expected err(${expected["error"]}), got ok")
        }
        val ok = info.province == expected["province"] as String &&
            info.regency == expected["regency"] as String &&
            info.district == expected["district"] as String &&
            info.day == (expected["day"] as Long).toUByte() &&
            info.month == (expected["month"] as Long).toUByte() &&
            info.yy == (expected["yy"] as Long).toUByte() &&
            info.isFemale == expected["is_female"] as Boolean &&
            info.gender == parseGender(expected["gender"] as String?) &&
            info.serial == expected["serial"] as String
        if (!ok) {
            fail("$context case '$caseName' parsed field mismatch")
        }
    } catch (err: FfiNikException) {
        if (status != "err") {
            fail("$context case '$caseName' expected ok, got error $err")
        }
        val expErr = expected["error"] as String
        val matched = when (expErr) {
            "format" -> err is FfiNikException.Format
            "birth_date" -> err is FfiNikException.BirthDate
            "serial" -> err is FfiNikException.Serial
            "region" -> err is FfiNikException.Region && err.code == expected["code"] as String
            else -> false
        }
        if (!matched) {
            fail("$context case '$caseName' error mismatch: expected $expErr, got $err")
        }
    }
}

@Suppress("UNCHECKED_CAST")
fun main(args: Array<String>) {
    if (args.isEmpty()) {
        fail("usage: VerifyNikVectorsKt <path-to-nik.json>")
    }

    val root = MiniJson(File(args[0]).readText()).parse() as Map<String, Any?>
    val testRegions = (root["test_regions"] as List<Any?>).map { it as String }
    val parseCases = root["parse_cases"] as List<Map<String, Any?>>
    val crossCheckCases = root["cross_check_cases"] as List<Map<String, Any?>>

    for (tc in parseCases) {
        val name = tc["name"] as String
        val nik = tc["nik"] as String
        val expected = tc["expected"] as Map<String, Any?>
        verifyParse(name, expected, "custom_regions") {
            parseNikWithRegions(nik, testRegions)
        }
        verifyParse(name, expected, "embedded_wilayah") {
            parseNik(nik)
        }
    }

    for (tc in crossCheckCases) {
        val name = tc["name"] as String
        val nik = tc["nik"] as String
        val expectedReasons = (tc["expected_reasons"] as List<Any?>).map { it as String }
        val info = parseNikWithRegions(nik, testRegions)
        val res = crossCheckNik(
            info,
            tc["printed_dob"] as String?,
            parseGender(tc["printed_gender"] as String?),
            tc["printed_province_code"] as String?,
            tc["printed_regency_code"] as String?,
        )
        val actualReasons = res.reasonCodes.map { reasonCodeAsStr(it) }
        if (actualReasons != expectedReasons) {
            fail("cross_check case '$name' reason_codes mismatch: $actualReasons != $expectedReasons")
        }
        if (res.isConsistent != expectedReasons.isEmpty()) {
            fail("cross_check case '$name' is_consistent mismatch")
        }
    }

    if (!regionExists("31") || !regionExists("317101") || regionName("317101") != "Gambir") {
        fail("expected Jakarta / Gambir region lookup to succeed")
    }
    if (!regionExists("910101") || !regionExists("930101")) {
        fail("expected historical 910101 and current 930101 regions to exist")
    }
    if (regionExists("99") || regionName("99") != null) {
        fail("expected unknown region 99 to be absent")
    }

    val w = 32u
    val h = 32u
    val flat = ByteArray((w * h * 3u).toInt()) { 128.toByte() }
    val flatQ = computeQualityMetrics(flat, w, h, 3u)
    if (abs(flatQ.blurLaplacianVar) >= 1e-6f || abs(flatQ.meanLuminance - 128f) >= 1e-4f || abs(flatQ.glareRatio) >= 1e-6f) {
        fail("flat quality metrics mismatch")
    }

    val checker = ByteArray((w * h * 4u).toInt())
    for (y in 0 until h.toInt()) {
        for (x in 0 until w.toInt()) {
            val v = if ((x + y) % 2 == 0) 200.toByte() else 40.toByte()
            val idx = (y * w.toInt() + x) * 4
            checker[idx] = v
            checker[idx + 1] = v
            checker[idx + 2] = v
            checker[idx + 3] = 255.toByte()
        }
    }
    val sharpQ = computeQualityMetrics(checker, w, h, 4u)
    if (sharpQ.blurLaplacianVar <= 1000f) {
        fail("checkerboard quality metrics expected > 1000")
    }

    val glare = ByteArray(10 * 10 * 3) { 100.toByte() }
    for (i in 0 until 20) {
        glare[i * 3] = 255.toByte()
        glare[i * 3 + 1] = 255.toByte()
        glare[i * 3 + 2] = 255.toByte()
    }
    val glareQ = computeQualityMetrics(glare, 10u, 10u, 3u)
    if (abs(glareQ.glareRatio - 0.2f) >= 1e-5f) {
        fail("glare ratio mismatch: ${glareQ.glareRatio}")
    }

    println("Kotlin parity OK: ${parseCases.size} parse cases (x2), ${crossCheckCases.size} cross-check cases, region lookup, quality metrics.")
}
