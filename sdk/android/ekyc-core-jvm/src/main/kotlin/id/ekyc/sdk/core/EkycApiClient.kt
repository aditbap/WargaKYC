package id.ekyc.sdk.core

import java.io.ByteArrayOutputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.UUID

class EkycApiException(val problem: ProblemDetails) :
    RuntimeException(problem.detail ?: problem.title ?: "HTTP ${problem.status}")

/**
 * Zero-dependency HTTP client for the eKYC `/v1/sessions/{id}/` capture endpoints.
 */
class EkycApiClient(
    apiBaseUrl: String,
    sessionId: String,
    private val sessionToken: String,
    private val connectTimeoutMs: Int = 15_000,
    private val readTimeoutMs: Int = 30_000,
) {
    private val baseUrl: String = apiBaseUrl.trim().trimEnd('/')
    private val encodedSessionId: String = URLEncoder.encode(sessionId.trim(), "UTF-8")

    init {
        require(baseUrl.isNotEmpty()) { "apiBaseUrl is required" }
        require(sessionId.trim().isNotEmpty()) { "sessionId is required" }
        require(sessionToken.trim().isNotEmpty()) { "sessionToken is required" }
    }

    private fun endpoint(suffix: String): URL =
        URI("$baseUrl/v1/sessions/$encodedSessionId$suffix").toURL()

    fun getChallenge(): ChallengeResponse {
        val conn = openConnection("/challenge", "GET")
        val body = readResponseOrThrow(conn)
        val obj = EkycJson.parseObject(body)
        val stepsRaw = (obj["steps"] as? List<*>) ?: emptyList<Any?>()
        val flashRaw = (obj["flash_sequence"] as? List<*>)?.mapNotNull { it?.toString() }
        return ChallengeResponse(
            nonce = obj["nonce"]?.toString() ?: throw IllegalStateException("Missing nonce"),
            captureKey = obj["capture_key"]?.toString()
                ?: throw IllegalStateException("Missing capture_key"),
            steps = stepsRaw.mapNotNull { it?.toString() }.map { ChallengeStep.fromWireName(it) },
            flashSequence = flashRaw,
            expiresAt = obj["expires_at"]?.toString() ?: "",
        )
    }

    fun uploadDocument(
        challenge: ChallengeResponse,
        fileBytes: ByteArray,
        contentType: String,
        signals: CaptureSignals,
        timestampSec: Long = System.currentTimeMillis() / 1000L,
    ): UploadDocumentResponse {
        val mac = EkycCrypto.signCaptureMac(
            challenge.captureKey,
            challenge.nonce,
            fileBytes,
            timestampSec,
        )
        val ext = when (contentType) {
            "image/png" -> "png"
            "image/webp" -> "webp"
            else -> "jpg"
        }
        val boundary = "----EkycAndroid${UUID.randomUUID()}"
        val conn = openConnection("/document", "POST")
        conn.setRequestProperty("X-Timestamp", timestampSec.toString())
        conn.setRequestProperty("X-Capture-Mac", mac)
        conn.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
        conn.doOutput = true

        conn.outputStream.use { out ->
            writeTextPart(out, boundary, "side", "front")
            writeFilePart(out, boundary, "image", "ktp-front.$ext", contentType, fileBytes)
            writeTextPart(out, boundary, "capture_signals", EkycJson.stringify(signals.toJsonMap()))
            writeClosingBoundary(out, boundary)
        }

        val obj = EkycJson.parseObject(readResponseOrThrow(conn))
        val qualityObj = (obj["quality"] as? Map<*, *>) ?: emptyMap<Any?, Any?>()
        val issues = (qualityObj["issues"] as? List<*>)?.mapNotNull { it?.toString() } ?: emptyList()
        return UploadDocumentResponse(
            artifactId = obj["artifact_id"]?.toString() ?: "",
            quality = DocumentQualityReport(
                ok = qualityObj["ok"] as? Boolean ?: false,
                issues = issues,
            ),
        )
    }

    fun uploadSelfie(
        challenge: ChallengeResponse,
        frames: List<CapturedSelfieFrame>,
        signals: CaptureSignals,
        timestampSec: Long = System.currentTimeMillis() / 1000L,
    ): UploadSelfieResponse {
        require(frames.size in 3..30) {
            "Selfie upload requires 3 to 30 frames, got ${frames.size}"
        }
        val macs = frames.map { frame ->
            EkycCrypto.signCaptureMac(
                challenge.captureKey,
                challenge.nonce,
                frame.bytes,
                timestampSec,
            )
        }
        val boundary = "----EkycAndroid${UUID.randomUUID()}"
        val conn = openConnection("/selfie", "POST")
        conn.setRequestProperty("X-Timestamp", timestampSec.toString())
        conn.setRequestProperty("X-Capture-Mac", macs.joinToString(","))
        conn.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
        conn.doOutput = true

        conn.outputStream.use { out ->
            frames.forEachIndexed { idx, frame ->
                writeFilePart(
                    out,
                    boundary,
                    "frames[]",
                    "frame-$idx.jpg",
                    "image/jpeg",
                    frame.bytes,
                )
            }
            val metaJson = EkycJson.stringify(frames.map { it.meta.toJsonMap() })
            writeTextPart(out, boundary, "frame_meta", metaJson)
            writeTextPart(out, boundary, "capture_signals", EkycJson.stringify(signals.toJsonMap()))
            writeClosingBoundary(out, boundary)
        }

        val obj = EkycJson.parseObject(readResponseOrThrow(conn))
        val ids = (obj["artifact_ids"] as? List<*>)?.mapNotNull { it?.toString() } ?: emptyList()
        return UploadSelfieResponse(
            artifactIds = ids,
            faceFound = obj["face_found"] as? Boolean ?: false,
        )
    }

    fun submitSession(): SubmitSessionResponse {
        val conn = openConnection("/submit", "POST")
        val obj = EkycJson.parseObject(readResponseOrThrow(conn))
        return SubmitSessionResponse(
            status = obj["status"]?.toString() ?: "",
        )
    }

    private fun openConnection(suffix: String, method: String): HttpURLConnection {
        val conn = endpoint(suffix).openConnection() as HttpURLConnection
        conn.requestMethod = method
        conn.connectTimeout = connectTimeoutMs
        conn.readTimeout = readTimeoutMs
        conn.useCaches = false
        conn.setRequestProperty("Authorization", "Bearer $sessionToken")
        conn.setRequestProperty("Accept", "application/json")
        return conn
    }

    private fun readResponseOrThrow(conn: HttpURLConnection): String {
        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else (conn.errorStream ?: conn.inputStream)
        val body = stream?.use { input ->
            val buf = ByteArrayOutputStream()
            val chunk = ByteArray(4096)
            while (true) {
                val n = input.read(chunk)
                if (n < 0) break
                buf.write(chunk, 0, n)
            }
            buf.toString(StandardCharsets.UTF_8.name())
        } ?: ""

        if (code in 200..299) {
            return body
        }

        throw parseProblem(code, conn.responseMessage, conn.contentType, body)
    }

    private fun parseProblem(
        status: Int,
        statusText: String?,
        contentType: String?,
        body: String,
    ): EkycApiException {
        if (contentType != null && contentType.contains("json", ignoreCase = true) && body.isNotBlank()) {
            try {
                val obj = EkycJson.parseObject(body)
                val errors = (obj["errors"] as? List<*>).orEmpty().mapNotNull { item ->
                    val map = item as? Map<*, *> ?: return@mapNotNull null
                    ProblemFieldError(
                        field = map["field"]?.toString() ?: "",
                        code = map["code"]?.toString() ?: "",
                    )
                }
                return EkycApiException(
                    ProblemDetails(
                        status = (obj["status"] as? Number)?.toInt() ?: status,
                        type = obj["type"]?.toString(),
                        title = obj["title"]?.toString() ?: statusText,
                        detail = obj["detail"]?.toString(),
                        traceId = obj["trace_id"]?.toString(),
                        errors = errors,
                    ),
                )
            } catch (_: Exception) {
                // Fall back to plain problem details below.
            }
        }
        return EkycApiException(
            ProblemDetails(
                status = status,
                title = statusText ?: "Request failed",
                detail = body.take(300).takeIf { it.isNotBlank() },
            ),
        )
    }

    private fun writeTextPart(out: OutputStream, boundary: String, name: String, value: String) {
        val header = "--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n"
        out.write(header.toByteArray(StandardCharsets.UTF_8))
        out.write(value.toByteArray(StandardCharsets.UTF_8))
        out.write("\r\n".toByteArray(StandardCharsets.UTF_8))
    }

    private fun writeFilePart(
        out: OutputStream,
        boundary: String,
        name: String,
        filename: String,
        contentType: String,
        data: ByteArray,
    ) {
        val header = buildString {
            append("--$boundary\r\n")
            append("Content-Disposition: form-data; name=\"$name\"; filename=\"$filename\"\r\n")
            append("Content-Type: $contentType\r\n\r\n")
        }
        out.write(header.toByteArray(StandardCharsets.UTF_8))
        out.write(data)
        out.write("\r\n".toByteArray(StandardCharsets.UTF_8))
    }

    private fun writeClosingBoundary(out: OutputStream, boundary: String) {
        out.write("--$boundary--\r\n".toByteArray(StandardCharsets.UTF_8))
    }
}
