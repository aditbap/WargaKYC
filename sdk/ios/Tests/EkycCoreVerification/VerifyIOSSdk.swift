import Darwin
import Foundation

private func fail(_ message: String) -> Never {
    fputs("FAIL: \(message)\n", stderr)
    exit(1)
}

private func checkTrue(_ condition: Bool, _ message: String) {
    if !condition { fail(message) }
}

private func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    if actual != expected {
        fail("\(message) (expected=\(expected), actual=\(actual))")
    }
}

private struct HmacVectors: Decodable {
    let requestSigning: RequestSigning
    let webhookSigning: WebhookSigning

    enum CodingKeys: String, CodingKey {
        case requestSigning = "request_signing"
        case webhookSigning = "webhook_signing"
    }

    struct RequestSigning: Decodable {
        let secret: String
        let method: String
        let pathWithQuery: String
        let timestamp: Int64
        let body: String
        let signature: String

        enum CodingKeys: String, CodingKey {
            case secret, method, timestamp, body, signature
            case pathWithQuery = "path_with_query"
        }
    }

    struct WebhookSigning: Decodable {
        let secret: String
        let timestamp: Int64
        let body: String
        let signature: String
    }
}

private struct NikVectors: Decodable {
    let testRegions: [String]
    let parseCases: [ParseCase]

    enum CodingKeys: String, CodingKey {
        case testRegions = "test_regions"
        case parseCases = "parse_cases"
    }

    struct ParseCase: Decodable {
        let name: String
        let nik: String
        let expected: Expected
    }

    struct Expected: Decodable {
        let status: String
        let province: String?
        let gender: String?
    }
}

private struct RecordedRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

/// Minimal local loopback HTTP/1.1 mock server backed by POSIX sockets (`Darwin`).
private final class LocalMockServer: @unchecked Sendable {
    private let listenFd: Int32
    let port: UInt16
    private let lock = NSLock()
    private var stopRequested = false
    private let handler: (RecordedRequest) -> (Int, String, String)
    private var thread: Thread?

    init(handler: @escaping (RecordedRequest) -> (Int, String, String)) {
        self.handler = handler
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { fail("socket() failed") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(0).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            Darwin.close(fd)
            fail("bind() failed with errno \(errno)")
        }
        guard Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            fail("listen() failed")
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &addrLen)
            }
        }
        guard nameRes == 0 else {
            Darwin.close(fd)
            fail("getsockname() failed")
        }

        self.listenFd = fd
        self.port = UInt16(bigEndian: boundAddr.sin_port)
    }

    func start() {
        let t = Thread { [weak self] in
            self?.serveLoop()
        }
        self.thread = t
        t.start()
    }

    func stop() {
        lock.lock()
        stopRequested = true
        lock.unlock()
        Darwin.shutdown(listenFd, SHUT_RDWR)
        Darwin.close(listenFd)
    }

    private func isStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopRequested
    }

    private func serveLoop() {
        while !isStopped() {
            let clientFd = Darwin.accept(listenFd, nil, nil)
            if clientFd < 0 {
                if isStopped() { break }
                continue
            }
            handleClient(clientFd)
            Darwin.close(clientFd)
        }
    }

    private func handleClient(_ fd: Int32) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        let headerSep = Data("\r\n\r\n".utf8)
        var headerEnd: Range<Data.Index>?
        var expectedBodyLen = 0

        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(contentsOf: chunk[0..<n])
            if headerEnd == nil, let range = buffer.range(of: headerSep) {
                headerEnd = range
                let headerText = String(decoding: buffer[buffer.startIndex..<range.lowerBound], as: UTF8.self)
                for line in headerText.split(separator: "\r\n").dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                        expectedBodyLen = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                }
            }
            if let end = headerEnd {
                let haveBody = buffer.count - end.upperBound
                if haveBody >= expectedBodyLen { break }
            }
        }

        guard let end = headerEnd else { return }
        let headerText = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return }
        let reqParts = requestLine.split(separator: " ")
        guard reqParts.count >= 2 else { return }
        var headers = [String: String]()
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2 {
                headers[kv[0].trimmingCharacters(in: .whitespaces).lowercased()] = kv[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let body = Data(buffer[end.upperBound..<buffer.endIndex])
        let recorded = RecordedRequest(
            method: String(reqParts[0]),
            path: String(reqParts[1]),
            headers: headers,
            body: body
        )
        let (status, contentType, respBody) = handler(recorded)
        let respBytes = Data(respBody.utf8)
        let statusText = status == 200 ? "OK" : status == 201 ? "Created" : status == 202 ? "Accepted" : "Error"
        let head = "HTTP/1.1 \(status) \(statusText)\r\nContent-Type: \(contentType)\r\nContent-Length: \(respBytes.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(respBytes)
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                let n = Darwin.write(fd, base.advanced(by: sent), payload.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
    }
}

private func extractBoundary(_ contentType: String?) -> String {
    guard let ct = contentType else { fail("Missing Content-Type") }
    for part in ct.split(separator: ";") {
        let trimmed = part.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("boundary=") {
            return String(trimmed.dropFirst("boundary=".count))
        }
    }
    fail("Missing multipart boundary in \(ct)")
}

private func extractMultipartParts(body: Data, boundary: String, name: String) -> [Data] {
    let delimiter = Data("--\(boundary)".utf8)
    let crlfcrlf = Data("\r\n\r\n".utf8)
    let target = "name=\"\(name)\""
    var results = [Data]()
    var searchStart = body.startIndex
    var ranges = [Range<Data.Index>]()

    while let found = body.range(of: delimiter, in: searchStart..<body.endIndex) {
        ranges.append(found)
        searchStart = found.upperBound
    }
    guard ranges.count >= 2 else { return results }
    for i in 0..<(ranges.count - 1) {
        let segStart = ranges[i].upperBound
        let segEnd = ranges[i + 1].lowerBound
        if segEnd <= segStart { continue }
        var seg = body[segStart..<segEnd]
        if seg.starts(with: Data("\r\n".utf8)) {
            seg = seg.dropFirst(2)
        }
        guard let headerEnd = seg.range(of: crlfcrlf) else { continue }
        let headerText = String(decoding: seg[seg.startIndex..<headerEnd.lowerBound], as: UTF8.self)
        guard headerText.contains(target) else { continue }
        var content = Data(seg[headerEnd.upperBound..<seg.endIndex])
        if content.count >= 2 && content.suffix(2) == Data("\r\n".utf8) {
            content.removeLast(2)
        }
        results.append(content)
    }
    return results
}

private func testHmacVectorsAndClientDataHash(_ path: String) throws {
    let vectors = try JSONDecoder().decode(HmacVectors.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    let reqSig = EkycCrypto.signRequest(
        secret: vectors.requestSigning.secret,
        method: vectors.requestSigning.method,
        pathWithQuery: vectors.requestSigning.pathWithQuery,
        timestampSec: vectors.requestSigning.timestamp,
        body: vectors.requestSigning.body
    )
    checkEqual(reqSig, vectors.requestSigning.signature, "HMAC request_signing vector mismatch")

    let whOk = EkycCrypto.verifyWebhookSignature(
        secret: vectors.webhookSigning.secret,
        timestampSec: vectors.webhookSigning.timestamp,
        rawBody: vectors.webhookSigning.body,
        signatureHeader: vectors.webhookSigning.signature,
        nowUnixSec: vectors.webhookSigning.timestamp
    )
    checkTrue(whOk, "webhook signature vector must verify")
    let whStale = EkycCrypto.verifyWebhookSignature(
        secret: vectors.webhookSigning.secret,
        timestampSec: vectors.webhookSigning.timestamp,
        rawBody: vectors.webhookSigning.body,
        signatureHeader: vectors.webhookSigning.signature,
        nowUnixSec: vectors.webhookSigning.timestamp + 301
    )
    checkTrue(!whStale, "stale webhook signature must fail")

    let h1 = EkycCrypto.appAttestClientDataHash(sessionId: "ses_01JF3K8Z9Q0000000000000000", challengeNonceB64Url: "iosNonce_123-abc")
    let h2 = EkycCrypto.appAttestClientDataHash(sessionId: "ses_01JF3K8Z9Q0000000000000000", challengeNonceB64Url: "iosNonce_123-abc")
    checkEqual(h1, h2, "appAttestClientDataHash determinism")
    checkEqual(h1.count, 43, "appAttestClientDataHash length")
    checkTrue(!h1.contains("="), "appAttestClientDataHash unpadded")

    let keyB64 = EkycCrypto.base64UrlEncodeNoPad(Data((1...32).map { UInt8($0) }))
    let nonceB64 = EkycCrypto.base64UrlEncodeNoPad(Data((0..<16).map { UInt8(0xA0 + $0) }))
    let mac = try EkycCrypto.signCaptureMac(captureKeyB64Url: keyB64, nonceB64Url: nonceB64, fileBytes: Data("hello".utf8), timestampSec: 1_765_330_000)
    checkEqual(mac.count, 64, "X-Capture-Mac length")
}

private func testUniFfiBridgeAndQualityParity(_ path: String) throws {
    let vectors = try JSONDecoder().decode(NikVectors.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    let bridge = UniFfiCoreBridge()
    var okCount = 0
    for tc in vectors.parseCases where tc.expected.status == "ok" {
        let info = try bridge.parseNikWithRegions(nik: tc.nik, regions: vectors.testRegions)
        checkEqual(info.province, tc.expected.province, "UniFFI \(tc.name) province")
        let expGender: FfiGender = tc.expected.gender == "female" ? .female : .male
        checkEqual(info.gender, expGender, "UniFFI \(tc.name) gender")
        okCount += 1
    }
    checkTrue(okCount > 5, "expected valid NIK cases")
    checkTrue(bridge.regionExists(code: "317101"), "Gambir exists via UniFFI")
    checkEqual(bridge.regionName(code: "317101"), "Gambir", "Gambir name via UniFFI")

    let w = 32
    let h = 32
    var checker = Data(capacity: w * h * 4)
    for y in 0..<h {
        for x in 0..<w {
            let v: UInt8 = (x + y) % 2 == 0 ? 200 : 40
            checker.append(contentsOf: [v, v, v, 255])
        }
    }
    let nativeAssess = try QualityEvaluator.evaluateFrame(
        pixels: checker, width: w, height: h, thresholds: .defaultDocument, channels: 4, nativeBridge: bridge, sourceWidth: 1280, sourceHeight: 720
    )
    let swiftAssess = try QualityEvaluator.evaluateFrame(
        pixels: checker, width: w, height: h, thresholds: .defaultDocument, channels: 4, nativeBridge: nil, sourceWidth: 1280, sourceHeight: 720
    )
    checkEqual(nativeAssess.source, "uniffi", "native quality source")
    checkEqual(swiftAssess.source, "swift", "fallback quality source")
    checkTrue(nativeAssess.ok && swiftAssess.ok, "checkerboard should pass quality")
    checkTrue(abs(nativeAssess.metrics.blurLaplacianVar - swiftAssess.metrics.blurLaplacianVar) < 1e-2, "blur parity")
    checkTrue(abs(nativeAssess.metrics.glareRatio - swiftAssess.metrics.glareRatio) < 1e-6, "glare parity")
    checkTrue(abs(nativeAssess.metrics.meanLuminance - swiftAssess.metrics.meanLuminance) < 1e-4, "luma parity")
}

private func testSimulatorAndEnvironmentSignals() {
    let iphone16 = IOSEnvironmentSnapshot(
        isSimulatorTarget: false,
        simulatorEnvVarsPresent: false,
        modelIdentifier: "iPhone",
        hardwareMachine: "iPhone17,1",
        osVersion: "ios 18.2",
        cameraLabels: ["Front Camera", "Back Triple Camera"]
    )
    checkEqual(SimulatorDetector.detectEnvFlags(iphone16), [], "physical iPhone must have no flags")

    let sim = IOSEnvironmentSnapshot(
        isSimulatorTarget: true,
        simulatorEnvVarsPresent: true,
        modelIdentifier: "iPhone Simulator",
        hardwareMachine: "arm64",
        osVersion: "ios 18.2",
        cameraLabels: ["OBS Virtual Camera"],
        jailbreakPathsPresent: true,
        injectedDylibs: ["/usr/lib/FridaGadget.dylib"]
    )
    let flags = SimulatorDetector.detectEnvFlags(sim)
    checkTrue(flags.contains("emulator"), "simulator must emit emulator")
    checkTrue(flags.contains("virtual_camera_suspected"), "virtual camera must emit flag")
    checkTrue(flags.contains("rooted"), "jailbreak must emit rooted")
    checkTrue(flags.contains("frida"), "frida dylib must emit frida")

    let x86Sim = IOSEnvironmentSnapshot(hardwareMachine: "x86_64")
    checkTrue(SimulatorDetector.isSimulator(x86Sim), "x86_64 must be detected as simulator")
}

private final class CaptureStore: @unchecked Sendable {
    private let lock = NSLock()
    var docSignals: CaptureSignals?
    var selfieSignals: CaptureSignals?
    var docMacVerified = false
    var selfieMacVerified = false

    func recordDoc(_ sig: CaptureSignals, macOk: Bool) {
        lock.lock(); defer { lock.unlock() }
        docSignals = sig
        docMacVerified = macOk
    }

    func recordSelfie(_ sig: CaptureSignals, macOk: Bool) {
        lock.lock(); defer { lock.unlock() }
        selfieSignals = sig
        selfieMacVerified = macOk
    }
}

private func testEndToEndMockHttpFlow() throws {
    let sessionId = "ses_01JF3K8Z9Q0000000000000002"
    let sessionToken = "v4.public.mock_ios_token"
    let challengeNonce = EkycCrypto.base64UrlEncodeNoPad(Data((0..<16).map { UInt8(0x31 + $0) }))
    let captureKey = EkycCrypto.base64UrlEncodeNoPad(Data((0..<32).map { UInt8(0x41 + $0) }))
    let expectedHash = EkycCrypto.appAttestClientDataHash(sessionId: sessionId, challengeNonceB64Url: challengeNonce)
    let store = CaptureStore()

    let server = LocalMockServer { req in
        if req.path == "/v1/sessions/\(sessionId)/challenge" {
            checkEqual(req.method, "GET", "challenge method")
            checkEqual(req.headers["authorization"], "Bearer \(sessionToken)", "challenge auth")
            let json = "{\"nonce\":\"\(challengeNonce)\",\"capture_key\":\"\(captureKey)\",\"steps\":[\"turn_left\",\"turn_right\",\"blink\"],\"flash_sequence\":null,\"expires_at\":\"2030-01-01T00:00:00Z\"}"
            return (200, "application/json", json)
        }
        if req.path == "/v1/sessions/\(sessionId)/document" {
            let ts = Int64(req.headers["x-timestamp"] ?? "") ?? 0
            let mac = req.headers["x-capture-mac"] ?? ""
            let boundary = extractBoundary(req.headers["content-type"])
            let imgParts = extractMultipartParts(body: req.body, boundary: boundary, name: "image")
            checkEqual(imgParts.count, 1, "expected 1 doc image")
            let expectedMac = (try? EkycCrypto.signCaptureMac(captureKeyB64Url: captureKey, nonceB64Url: challengeNonce, fileBytes: imgParts[0], timestampSec: ts)) ?? ""
            checkEqual(mac, expectedMac, "document X-Capture-Mac verified by server")
            let sigParts = extractMultipartParts(body: req.body, boundary: boundary, name: "capture_signals")
            let decoded = try! JSONDecoder().decode(CaptureSignals.self, from: sigParts[0])
            store.recordDoc(decoded, macOk: mac == expectedMac)
            return (201, "application/json", "{\"artifact_id\":\"art_ios_doc\",\"quality\":{\"ok\":true,\"issues\":[]}}")
        }
        if req.path == "/v1/sessions/\(sessionId)/selfie" {
            let ts = Int64(req.headers["x-timestamp"] ?? "") ?? 0
            let macs = (req.headers["x-capture-mac"] ?? "").split(separator: ",").map(String.init)
            let boundary = extractBoundary(req.headers["content-type"])
            let frames = extractMultipartParts(body: req.body, boundary: boundary, name: "frames[]")
            checkEqual(frames.count, 4, "expected 4 selfie frames")
            checkEqual(macs.count, 4, "expected 4 MACs")
            for i in 0..<4 {
                let expectedMac = (try? EkycCrypto.signCaptureMac(captureKeyB64Url: captureKey, nonceB64Url: challengeNonce, fileBytes: frames[i], timestampSec: ts)) ?? ""
                checkEqual(macs[i], expectedMac, "selfie frame \(i) X-Capture-Mac verified by server")
            }
            let sigParts = extractMultipartParts(body: req.body, boundary: boundary, name: "capture_signals")
            let decoded = try! JSONDecoder().decode(CaptureSignals.self, from: sigParts[0])
            store.recordSelfie(decoded, macOk: true)
            return (201, "application/json", "{\"artifact_ids\":[\"a0\",\"a1\",\"a2\",\"a3\"],\"face_found\":true}")
        }
        if req.path == "/v1/sessions/\(sessionId)/submit" {
            checkEqual(req.method, "POST", "submit method")
            return (202, "application/json", "{\"status\":\"submitted\"}")
        }
        if req.path == "/v1/sessions/ses_err/challenge" {
            return (409, "application/problem+json", "{\"type\":\"ekyc/invalid-state\",\"title\":\"Conflict\",\"status\":409,\"detail\":\"already submitted\",\"trace_id\":\"trc_ios_1\"}")
        }
        return (404, "application/json", "{}")
    }
    server.start()
    defer { server.stop() }

    let baseUrl = "http://127.0.0.1:\(server.port)"
    let api = try EkycApiClient(apiBaseUrl: baseUrl, sessionId: sessionId, sessionToken: sessionToken)
    var clock: Int64 = 1_000
    let sm = ChallengeStateMachine(steps: [.turnLeft, .turnRight, .blink], clockMs: { clock += 140; return clock })
    for i in 0..<4 { sm.recordFrame(Data("ios-jpeg-\(i)".utf8)) }
    checkTrue(sm.isComplete, "ChallengeStateMachine complete")

    final class TestAttestProvider: AppAttestTokenProvider, @unchecked Sendable {
        var capturedHash: String?
        func requestToken(clientDataHash: String) -> String? {
            capturedHash = clientDataHash
            let env = AppAttestTokenEnvelope(
                keyId: "key-123",
                bundleId: "id.ekyc.demo",
                teamId: "TEAM123456",
                clientDataHash: clientDataHash,
                attestationObject: "bW9jaw",
                environment: "production",
                timestampMillis: 1_765_330_000_000
            )
            return try? env.encodeToken()
        }
    }

    let attest = TestAttestProvider()
    let genuine = EkycSessionController(
        sessionId: sessionId,
        workflow: .ktpSelfie,
        apiClient: api,
        appAttestProvider: attest,
        environmentProvider: {
            IOSEnvironmentSnapshot(modelIdentifier: "iPhone", hardwareMachine: "iPhone17,1", osVersion: "ios 18.2", cameraLabels: ["Front Camera"])
        }
    )
    let res = try genuine.completeVerification(
        documentBytes: Data("ios-ktp-jpeg".utf8),
        selfieFrames: sm.collectedFrames(),
        timestampSec: 1_765_330_000
    )
    checkEqual(attest.capturedHash, expectedHash, "App Attest clientDataHash binding")
    checkEqual(res.status, "submitted", "submitted status")
    checkEqual(res.documentArtifactId, "art_ios_doc", "document artifact id")
    checkEqual(res.selfieArtifactIds.count, 4, "selfie count")
    checkTrue(store.docMacVerified && store.selfieMacVerified, "server MAC checks")
    checkEqual(store.docSignals?.channel, "ios_native", "channel ios_native")
    checkEqual(store.docSignals?.envFlags, [], "genuine iPhone env_flags empty")
    checkEqual(store.docSignals?.attestation?.type, "app_attest", "attestation type app_attest")
    checkTrue(!(store.docSignals?.attestation?.token?.isEmpty ?? true), "app_attest token present")

    let simController = EkycSessionController(
        sessionId: sessionId,
        workflow: .selfieOnly,
        apiClient: api,
        appAttestProvider: NoOpAppAttestProvider(),
        environmentProvider: {
            IOSEnvironmentSnapshot(isSimulatorTarget: true, modelIdentifier: "iPhone Simulator", hardwareMachine: "arm64", osVersion: "ios 18.2")
        }
    )
    _ = try simController.completeVerification(selfieFrames: sm.collectedFrames(), timestampSec: 1_765_330_005)
    checkTrue(store.selfieSignals?.envFlags.contains("emulator") == true, "simulator emits emulator env_flag")

    let errApi = try EkycApiClient(apiBaseUrl: baseUrl, sessionId: "ses_err", sessionToken: sessionToken)
    var gotConflict = false
    do {
        _ = try errApi.getChallenge()
    } catch let err as EkycApiError {
        gotConflict = err.problem.status == 409 && err.problem.traceId == "trc_ios_1"
    }
    checkTrue(gotConflict, "RFC 9457 error parsing")

    checkTrue(EkycMessages.forLocale(.idID).title.contains("Verifikasi"), "id-ID title")
    checkTrue(EkycMessages.forLocale(.enUS).title.contains("Verification"), "en-US title")
}

@main
struct VerifyIOSSdk {
    static func main() throws {
        guard CommandLine.arguments.count >= 3 else {
            fail("usage: verify_ios_sdk <hmac.json> <nik.json>")
        }
        try testHmacVectorsAndClientDataHash(CommandLine.arguments[1])
        try testUniFfiBridgeAndQualityParity(CommandLine.arguments[2])
        testSimulatorAndEnvironmentSignals()
        try testEndToEndMockHttpFlow()
        print("iOS SDK core Swift verification OK: HMAC vectors, App Attest clientDataHash, UniFFI NIK/quality parity, simulator flags, mock-HTTP end-to-end flow.")
    }
}
