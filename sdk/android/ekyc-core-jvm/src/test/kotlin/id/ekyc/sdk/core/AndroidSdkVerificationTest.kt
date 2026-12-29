package id.ekyc.sdk.core

import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.InetSocketAddress
import java.nio.charset.StandardCharsets
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.system.exitProcess
import uniffi.ekyc_core_ffi.FfiGender

private fun checkTrue(condition: Boolean, message: String) {
    if (!condition) {
        System.err.println("FAIL: $message")
        exitProcess(1)
    }
}

private fun checkEquals(actual: Any?, expected: Any?, message: String) {
    if (actual != expected) {
        System.err.println("FAIL: $message (expected=$expected, actual=$actual)")
        exitProcess(1)
    }
}

private fun readAllBytes(exchange: HttpExchange): ByteArray = exchange.requestBody.use { input ->
    val buf = ByteArrayOutputStream()
    val chunk = ByteArray(4096)
    while (true) {
        val n = input.read(chunk)
        if (n < 0) break
        buf.write(chunk, 0, n)
    }
    buf.toByteArray()
}

private fun extractMultipartPartBytes(body: ByteArray, boundary: String, partName: String): List<ByteArray> {
    val results = ArrayList<ByteArray>()
    val marker = "--$boundary".toByteArray(StandardCharsets.ISO_8859_1)
    val bodyStr = String(body, StandardCharsets.ISO_8859_1)
    val boundaryStr = "--$boundary"
    val segments = bodyStr.split(boundaryStr)
    val nameToken = "name=\"$partName\""
    for (seg in segments) {
        if (!seg.startsWith("\r\n")) continue
        val headerEnd = seg.indexOf("\r\n\r\n")
        if (headerEnd < 0) continue
        val headers = seg.substring(2, headerEnd)
        if (!headers.contains(nameToken)) continue
        var content = seg.substring(headerEnd + 4)
        if (content.endsWith("\r\n")) {
            content = content.substring(0, content.length - 2)
        }
        results.add(content.toByteArray(StandardCharsets.ISO_8859_1))
    }
    checkTrue(marker.isNotEmpty(), "boundary marker non-empty")
    return results
}

private fun extractBoundary(contentType: String?): String {
    requireNotNull(contentType) { "Missing Content-Type" }
    val part = contentType.split(";").map { it.trim() }.firstOrNull { it.startsWith("boundary=") }
        ?: error("Missing boundary in Content-Type: $contentType")
    return part.removePrefix("boundary=")
}

private fun respondJson(exchange: HttpExchange, status: Int, json: String, contentType: String = "application/json") {
    val bytes = json.toByteArray(StandardCharsets.UTF_8)
    exchange.responseHeaders.set("Content-Type", contentType)
    exchange.sendResponseHeaders(status, bytes.size.toLong())
    exchange.responseBody.use { it.write(bytes) }
}

@Suppress("UNCHECKED_CAST")
private fun testHmacVectorsAndNonce(hmacVectorsPath: String) {
    val root = EkycJson.parseObject(File(hmacVectorsPath).readText())
    val req = root["request_signing"] as Map<String, Any?>
    val computedSig = EkycCrypto.signRequest(
        secret = req["secret"] as String,
        method = req["method"] as String,
        pathWithQuery = req["path_with_query"] as String,
        timestampSec = (req["timestamp"] as Number).toLong(),
        body = req["body"] as String,
    )
    checkEquals(computedSig, req["signature"] as String, "HMAC request_signing vector mismatch")

    val wh = root["webhook_signing"] as Map<String, Any?>
    val whOk = EkycCrypto.verifyWebhookSignature(
        secret = wh["secret"] as String,
        timestampSec = (wh["timestamp"] as Number).toLong(),
        rawBody = wh["body"] as String,
        signatureHeader = wh["signature"] as String,
        nowUnixSec = (wh["timestamp"] as Number).toLong(),
    )
    checkTrue(whOk, "webhook signature vector must verify")
    val whBad = EkycCrypto.verifyWebhookSignature(
        secret = wh["secret"] as String,
        timestampSec = (wh["timestamp"] as Number).toLong(),
        rawBody = wh["body"] as String,
        signatureHeader = wh["signature"] as String,
        nowUnixSec = (wh["timestamp"] as Number).toLong() + 301L,
    )
    checkTrue(!whBad, "stale webhook signature must fail")

    val nonce1 = EkycCrypto.playIntegrityNonce("ses_01JF3K8Z9Q0000000000000000", "abcDEF_123-xyz")
    val nonce2 = EkycCrypto.playIntegrityNonce("ses_01JF3K8Z9Q0000000000000000", "abcDEF_123-xyz")
    checkEquals(nonce1, nonce2, "playIntegrityNonce must be deterministic")
    checkEquals(nonce1.length, 43, "playIntegrityNonce must be 43 base64url chars")
    checkTrue(!nonce1.contains('='), "playIntegrityNonce must not contain padding")

    val key32 = ByteArray(32) { (it + 1).toByte() }
    val keyB64 = EkycCrypto.base64UrlEncodeNoPad(key32)
    val challengeNonceB64 = EkycCrypto.base64UrlEncodeNoPad(ByteArray(16) { (0xA0 + it).toByte() })
    val mac = EkycCrypto.signCaptureMac(keyB64, challengeNonceB64, "hello".toByteArray(), 1_765_330_000L)
    checkEquals(mac.length, 64, "X-Capture-Mac must be 64 lowercase hex chars")
}

@Suppress("UNCHECKED_CAST")
private fun testUniFfiBridgeAndQualityParity(nikVectorsPath: String) {
    val root = EkycJson.parseObject(File(nikVectorsPath).readText())
    val parseCases = root["parse_cases"] as List<Map<String, Any?>>
    val testRegions = (root["test_regions"] as List<Any?>).map { it as String }

    var okCount = 0
    for (tc in parseCases) {
        val name = tc["name"] as String
        val nik = tc["nik"] as String
        val expected = tc["expected"] as Map<String, Any?>
        if (expected["status"] == "ok") {
            val info = UniFfiCoreBridge.parseNikWithRegions(nik, testRegions)
            checkEquals(info.province, expected["province"], "UniFfiBridge $name province")
            checkEquals(info.gender, if (expected["gender"] == "female") FfiGender.FEMALE else FfiGender.MALE, "UniFfiBridge $name gender")
            okCount++
        }
    }
    checkTrue(okCount > 5, "Expected valid NIK parse cases")
    checkTrue(UniFfiCoreBridge.regionExists("317101"), "Gambir exists via UniFFI")
    checkEquals(UniFfiCoreBridge.regionName("317101"), "Gambir", "Gambir name via UniFFI")

    // Exact parity between pure-Kotlin fallback and Rust UniFFI quality metrics
    val w = 32
    val h = 32
    val checker = ByteArray(w * h * 4)
    for (y in 0 until h) {
        for (x in 0 until w) {
            val v = if ((x + y) % 2 == 0) 200.toByte() else 40.toByte()
            val idx = (y * w + x) * 4
            checker[idx] = v
            checker[idx + 1] = v
            checker[idx + 2] = v
            checker[idx + 3] = 255.toByte()
        }
    }
    val nativeAssess = QualityEvaluator.evaluateFrame(
        pixels = checker,
        width = w,
        height = h,
        thresholds = QualityThresholds.DEFAULT_DOCUMENT,
        channels = 4,
        nativeBridge = UniFfiCoreBridge,
        sourceWidth = 1280,
        sourceHeight = 720,
    )
    val kotlinAssess = QualityEvaluator.evaluateFrame(
        pixels = checker,
        width = w,
        height = h,
        thresholds = QualityThresholds.DEFAULT_DOCUMENT,
        channels = 4,
        nativeBridge = null,
        sourceWidth = 1280,
        sourceHeight = 720,
    )
    checkEquals(nativeAssess.source, "uniffi", "native quality source")
    checkEquals(kotlinAssess.source, "kotlin", "fallback quality source")
    checkTrue(nativeAssess.ok && kotlinAssess.ok, "sharp checkerboard should pass quality")
    checkTrue(abs(nativeAssess.metrics.blurLaplacianVar - kotlinAssess.metrics.blurLaplacianVar) < 1e-2f, "blur parity")
    checkTrue(abs(nativeAssess.metrics.glareRatio - kotlinAssess.metrics.glareRatio) < 1e-6f, "glare parity")
    checkTrue(abs(nativeAssess.metrics.meanLuminance - kotlinAssess.metrics.meanLuminance) < 1e-4f, "luma parity")
}

private fun testEmulatorAndEnvironmentSignals() {
    val pixel8 = DeviceEnvironmentSnapshot(
        fingerprint = "google/shiba/shiba:15/AP3A.241005.015/12345678:user/release-keys",
        model = "Pixel 8",
        manufacturer = "Google",
        brand = "google",
        device = "shiba",
        product = "shiba",
        hardware = "shiba",
        board = "shiba",
        abis = listOf("arm64-v8a"),
        qemuProp = "0",
        sensorCount = 18,
        cameraLabels = listOf("Back Wide Camera"),
        osVersion = "android 15",
    )
    checkEquals(EmulatorDetector.detectEnvFlags(pixel8), emptyList<String>(), "physical Pixel 8 must have no flags")

    val avd = DeviceEnvironmentSnapshot(
        fingerprint = "google/sdk_gphone64_arm64/emu64a:14/UE1A/1234:userdebug/dev-keys",
        model = "sdk_gphone64_arm64",
        manufacturer = "Google",
        brand = "google",
        device = "emu64a",
        product = "sdk_gphone64_arm64",
        hardware = "ranchu",
        board = "goldfish_arm64",
        abis = listOf("arm64-v8a"),
        qemuProp = "1",
        sensorCount = 8,
        cameraLabels = listOf("Virtual Camera 1"),
        suBinaryPresent = true,
        osVersion = "android 14",
    )
    val avdFlags = EmulatorDetector.detectEnvFlags(avd)
    checkTrue(avdFlags.contains("emulator"), "AVD must emit emulator flag")
    checkTrue(avdFlags.contains("virtual_camera_suspected"), "virtual camera must emit flag")
    checkTrue(avdFlags.contains("rooted"), "su binary must emit rooted flag")

    val genymotion = DeviceEnvironmentSnapshot(
        manufacturer = "Genymotion",
        model = "Google Pixel 6",
        hardware = "vbox86",
        abis = listOf("x86_64"),
        sensorCount = 0,
    )
    checkTrue(EmulatorDetector.isEmulator(genymotion), "Genymotion must be flagged as emulator")
}

private fun testEndToEndMockHttpFlow() {
    val sessionId = "ses_01JF3K8Z9Q0000000000000001"
    val sessionToken = "v4.public.mock_session_token"
    val challengeNonceBytes = ByteArray(16) { (0x11 + it).toByte() }
    val challengeNonce = EkycCrypto.base64UrlEncodeNoPad(challengeNonceBytes)
    val captureKeyBytes = ByteArray(32) { (0x21 + it).toByte() }
    val captureKey = EkycCrypto.base64UrlEncodeNoPad(captureKeyBytes)
    val expectedIntegrityNonce = EkycCrypto.playIntegrityNonce(sessionId, challengeNonce)
    val receivedSignals = ConcurrentHashMap<String, String>()
    val receivedMacChecks = ConcurrentHashMap<String, Boolean>()

    val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
    val port = server.address.port
    val baseUrl = "http://127.0.0.1:$port"

    server.createContext("/v1/sessions/$sessionId/challenge") { ex ->
        checkEquals(ex.requestMethod, "GET", "challenge method")
        checkEquals(ex.requestHeaders.getFirst("Authorization"), "Bearer $sessionToken", "challenge auth")
        val json = EkycJson.stringify(
            linkedMapOf(
                "nonce" to challengeNonce,
                "capture_key" to captureKey,
                "steps" to listOf("turn_left", "turn_right", "blink"),
                "flash_sequence" to null,
                "expires_at" to "2030-01-01T00:00:00Z",
            ),
        )
        respondJson(ex, 200, json)
    }

    server.createContext("/v1/sessions/$sessionId/document") { ex ->
        val ts = ex.requestHeaders.getFirst("X-Timestamp")?.toLongOrNull() ?: error("missing X-Timestamp")
        val mac = ex.requestHeaders.getFirst("X-Capture-Mac") ?: error("missing X-Capture-Mac")
        val boundary = extractBoundary(ex.requestHeaders.getFirst("Content-Type"))
        val raw = readAllBytes(ex)
        val imagePart = extractMultipartPartBytes(raw, boundary, "image").single()
        val expectedMac = EkycCrypto.signCaptureMac(captureKey, challengeNonce, imagePart, ts)
        checkEquals(mac, expectedMac, "document X-Capture-Mac verified by server")
        receivedMacChecks["document"] = true
        val sigPart = String(extractMultipartPartBytes(raw, boundary, "capture_signals").single(), StandardCharsets.UTF_8)
        receivedSignals["document"] = sigPart
        respondJson(ex, 201, """{"artifact_id":"art_doc_1","quality":{"ok":true,"issues":[]}}""")
    }

    server.createContext("/v1/sessions/$sessionId/selfie") { ex ->
        val ts = ex.requestHeaders.getFirst("X-Timestamp")?.toLongOrNull() ?: error("missing X-Timestamp")
        val macs = (ex.requestHeaders.getFirst("X-Capture-Mac") ?: error("missing X-Capture-Mac")).split(",")
        val boundary = extractBoundary(ex.requestHeaders.getFirst("Content-Type"))
        val raw = readAllBytes(ex)
        val frameParts = extractMultipartPartBytes(raw, boundary, "frames[]")
        checkEquals(frameParts.size, 4, "expected 4 selfie frames")
        checkEquals(macs.size, frameParts.size, "expected 1 MAC per selfie frame")
        for (i in frameParts.indices) {
            val expectedMac = EkycCrypto.signCaptureMac(captureKey, challengeNonce, frameParts[i], ts)
            checkEquals(macs[i], expectedMac, "selfie frame $i X-Capture-Mac verified by server")
        }
        receivedMacChecks["selfie"] = true
        val sigPart = String(extractMultipartPartBytes(raw, boundary, "capture_signals").single(), StandardCharsets.UTF_8)
        receivedSignals["selfie"] = sigPart
        respondJson(ex, 201, """{"artifact_ids":["art_s0","art_s1","art_s2","art_s3"],"face_found":true}""")
    }

    server.createContext("/v1/sessions/$sessionId/submit") { ex ->
        checkEquals(ex.requestMethod, "POST", "submit method")
        respondJson(ex, 202, """{"status":"submitted"}""")
    }

    server.createContext("/v1/sessions/ses_err/challenge") { ex ->
        respondJson(
            ex,
            409,
            """{"type":"ekyc/invalid-state","title":"Conflict","status":409,"detail":"session already submitted","trace_id":"trc_123"}""",
            "application/problem+json",
        )
    }

    server.start()
    try {
        val api = EkycApiClient(baseUrl, sessionId, sessionToken)
        var clock = 1_000L
        val sm = ChallengeStateMachine(
            listOf(ChallengeStep.TURN_LEFT, ChallengeStep.TURN_RIGHT, ChallengeStep.BLINK),
            clockMs = { clock += 140L; clock },
        )
        repeat(4) { i -> sm.recordFrame("jpeg-frame-$i".toByteArray(StandardCharsets.ISO_8859_1)) }
        checkTrue(sm.isComplete, "ChallengeStateMachine should finish after 4 frames")

        // 1. Genuine device with Play Integrity token bound to expected nonce
        var capturedNonce: String? = null
        val genuineController = EkycSessionController(
            sessionId = sessionId,
            workflow = Workflow.KTP_SELFIE,
            apiClient = api,
            playIntegrityProvider = PlayIntegrityTokenProvider { nonce ->
                capturedNonce = nonce
                "mock.play.integrity.token.$nonce"
            },
            environmentProvider = {
                DeviceEnvironmentSnapshot(
                    fingerprint = "google/shiba/shiba:15/AP3A/1:user/release-keys",
                    model = "Pixel 8",
                    manufacturer = "Google",
                    brand = "google",
                    device = "shiba",
                    product = "shiba",
                    hardware = "shiba",
                    sensorCount = 18,
                    cameraLabels = listOf("Front Camera"),
                    osVersion = "android 15",
                )
            },
        )
        val result = genuineController.completeVerification(
            documentBytes = "mock-ktp-jpeg-bytes".toByteArray(StandardCharsets.ISO_8859_1),
            documentContentType = "image/jpeg",
            selfieFrames = sm.collectedFrames(),
            timestampSec = 1_765_330_000L,
        )
        checkEquals(capturedNonce, expectedIntegrityNonce, "Play Integrity nonce binding mismatch")
        checkEquals(result.status, "submitted", "expected submitted status")
        checkEquals(result.documentArtifactId, "art_doc_1", "document artifact id")
        checkEquals(result.selfieArtifactIds.size, 4, "selfie artifact count")
        checkTrue(receivedMacChecks["document"] == true && receivedMacChecks["selfie"] == true, "server MAC checks passed")

        @Suppress("UNCHECKED_CAST")
        val docSig = EkycJson.parseObject(receivedSignals["document"]!!)
        checkEquals(docSig["channel"], "android_native", "channel must be android_native")
        checkEquals(docSig["env_flags"], emptyList<Any?>(), "genuine device env_flags empty")
        @Suppress("UNCHECKED_CAST")
        val att = docSig["attestation"] as Map<String, Any?>
        checkEquals(att["type"], "play_integrity", "attestation type must be play_integrity")
        checkEquals(att["token"], "mock.play.integrity.token.$expectedIntegrityNonce", "token forwarded")

        // 2. Emulator flow emits env_flags = ["emulator"]
        val emulatorController = EkycSessionController(
            sessionId = sessionId,
            workflow = Workflow.SELFIE_ONLY,
            apiClient = api,
            playIntegrityProvider = NoOpPlayIntegrityProvider,
            environmentProvider = {
                DeviceEnvironmentSnapshot(
                    fingerprint = "google/sdk_gphone64_arm64/emu64a:14/UE1A/1:userdebug/dev-keys",
                    model = "sdk_gphone64_arm64",
                    hardware = "ranchu",
                    qemuProp = "1",
                    osVersion = "android 14",
                )
            },
        )
        emulatorController.completeVerification(
            selfieFrames = sm.collectedFrames(),
            timestampSec = 1_765_330_005L,
        )
        val emuSig = EkycJson.parseObject(receivedSignals["selfie"]!!)
        @Suppress("UNCHECKED_CAST")
        val emuFlags = (emuSig["env_flags"] as List<Any?>).map { it.toString() }
        checkTrue(emuFlags.contains("emulator"), "emulator flow must send emulator env_flag")

        // 3. RFC 9457 error parsing
        val errApi = EkycApiClient(baseUrl, "ses_err", sessionToken)
        var gotConflict = false
        try {
            errApi.getChallenge()
        } catch (e: EkycApiException) {
            gotConflict = e.problem.status == 409 && e.problem.traceId == "trc_123"
        }
        checkTrue(gotConflict, "RFC 9457 error parsing failed")

        // 4. Localization check
        checkTrue(EkycMessages.forLocale(EkycLocale.ID_ID).title.contains("Verifikasi"), "id-ID title")
        checkTrue(EkycMessages.forLocale(EkycLocale.EN_US).title.contains("Verification"), "en-US title")
    } finally {
        server.stop(0)
    }
}

fun main(args: Array<String>) {
    if (args.size < 2) {
        System.err.println("usage: AndroidSdkVerificationTestKt <hmac.json> <nik.json>")
        exitProcess(2)
    }
    testHmacVectorsAndNonce(args[0])
    testUniFfiBridgeAndQualityParity(args[1])
    testEmulatorAndEnvironmentSignals()
    testEndToEndMockHttpFlow()
    println("Android SDK core JVM verification OK: HMAC vectors, Play Integrity nonce, UniFFI NIK/quality parity, emulator flags, mock-HTTP end-to-end flow.")
}
