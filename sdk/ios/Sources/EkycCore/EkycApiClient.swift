import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct EkycApiError: Error, Sendable, Equatable {
    public let problem: ProblemDetails

    public init(problem: ProblemDetails) {
        self.problem = problem
    }
}

public enum EkycClientError: Error, Sendable {
    case invalidConfiguration(String)
    case invalidFrameCount(Int)
    case transport(String)
}

private final class ResultBox<T>: @unchecked Sendable {
    var value: Result<T, Error>?
}

/// Zero-dependency HTTP client for eKYC `/v1/sessions/{id}/` capture endpoints.
public final class EkycApiClient: Sendable {
    private let baseUrl: String
    private let sessionId: String
    private let sessionToken: String
    private let timeoutSeconds: TimeInterval

    public init(
        apiBaseUrl: String,
        sessionId: String,
        sessionToken: String,
        timeoutSeconds: TimeInterval = 30
    ) throws {
        let cleanBase = apiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        let cleanId = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanToken = sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBase.isEmpty else { throw EkycClientError.invalidConfiguration("apiBaseUrl is required") }
        guard !cleanId.isEmpty else { throw EkycClientError.invalidConfiguration("sessionId is required") }
        guard !cleanToken.isEmpty else { throw EkycClientError.invalidConfiguration("sessionToken is required") }

        self.baseUrl = cleanBase
        self.sessionId = cleanId
        self.sessionToken = cleanToken
        self.timeoutSeconds = timeoutSeconds
    }

    private func endpointURL(_ suffix: String) throws -> URL {
        let escapedId = sessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionId
        guard let url = URL(string: "\(baseUrl)/v1/sessions/\(escapedId)\(suffix)") else {
            throw EkycClientError.invalidConfiguration("Invalid endpoint URL")
        }
        return url
    }

    private func baseRequest(suffix: String, method: String) throws -> URLRequest {
        var req = URLRequest(url: try endpointURL(suffix), timeoutInterval: timeoutSeconds)
        req.httpMethod = method
        req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    public func getChallenge() throws -> ChallengeResponse {
        let req = try baseRequest(suffix: "/challenge", method: "GET")
        let data = try execute(req)
        return try JSONDecoder().decode(ChallengeResponse.self, from: data)
    }

    public func uploadDocument(
        challenge: ChallengeResponse,
        fileBytes: Data,
        contentType: String = "image/jpeg",
        signals: CaptureSignals,
        timestampSec: Int64 = Int64(Date().timeIntervalSince1970)
    ) throws -> UploadDocumentResponse {
        let mac = try EkycCrypto.signCaptureMac(
            captureKeyB64Url: challenge.captureKey,
            nonceB64Url: challenge.nonce,
            fileBytes: fileBytes,
            timestampSec: timestampSec
        )
        let ext: String
        switch contentType {
        case "image/png": ext = "png"
        case "image/webp": ext = "webp"
        default: ext = "jpg"
        }

        let boundary = "----EkycIOS\(UUID().uuidString)"
        var body = Data()
        appendTextPart(&body, boundary: boundary, name: "side", value: "front")
        appendFilePart(&body, boundary: boundary, name: "image", filename: "ktp-front.\(ext)", contentType: contentType, data: fileBytes)
        let signalsJson = String(decoding: try JSONEncoder().encode(signals), as: UTF8.self)
        appendTextPart(&body, boundary: boundary, name: "capture_signals", value: signalsJson)
        body.append(Data("--\(boundary)--\r\n".utf8))

        var req = try baseRequest(suffix: "/document", method: "POST")
        req.setValue(String(timestampSec), forHTTPHeaderField: "X-Timestamp")
        req.setValue(mac, forHTTPHeaderField: "X-Capture-Mac")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let data = try execute(req)
        return try JSONDecoder().decode(UploadDocumentResponse.self, from: data)
    }

    public func uploadSelfie(
        challenge: ChallengeResponse,
        frames: [CapturedSelfieFrame],
        signals: CaptureSignals,
        timestampSec: Int64 = Int64(Date().timeIntervalSince1970)
    ) throws -> UploadSelfieResponse {
        guard (3...30).contains(frames.count) else {
            throw EkycClientError.invalidFrameCount(frames.count)
        }

        var macs = [String]()
        let boundary = "----EkycIOS\(UUID().uuidString)"
        var body = Data()
        for (idx, frame) in frames.enumerated() {
            let mac = try EkycCrypto.signCaptureMac(
                captureKeyB64Url: challenge.captureKey,
                nonceB64Url: challenge.nonce,
                fileBytes: frame.bytes,
                timestampSec: timestampSec
            )
            macs.append(mac)
            appendFilePart(
                &body,
                boundary: boundary,
                name: "frames[]",
                filename: "frame-\(idx).jpg",
                contentType: "image/jpeg",
                data: frame.bytes
            )
        }
        let metaJson = String(decoding: try JSONEncoder().encode(frames.map { $0.meta }), as: UTF8.self)
        let signalsJson = String(decoding: try JSONEncoder().encode(signals), as: UTF8.self)
        appendTextPart(&body, boundary: boundary, name: "frame_meta", value: metaJson)
        appendTextPart(&body, boundary: boundary, name: "capture_signals", value: signalsJson)
        body.append(Data("--\(boundary)--\r\n".utf8))

        var req = try baseRequest(suffix: "/selfie", method: "POST")
        req.setValue(String(timestampSec), forHTTPHeaderField: "X-Timestamp")
        req.setValue(macs.joined(separator: ","), forHTTPHeaderField: "X-Capture-Mac")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let data = try execute(req)
        return try JSONDecoder().decode(UploadSelfieResponse.self, from: data)
    }

    public func submitSession() throws -> SubmitSessionResponse {
        let req = try baseRequest(suffix: "/submit", method: "POST")
        let data = try execute(req)
        return try JSONDecoder().decode(SubmitSessionResponse.self, from: data)
    }

    private func execute(_ request: URLRequest) throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox<(Data, HTTPURLResponse)>()
        session.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                box.value = .failure(EkycClientError.transport(error.localizedDescription))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                box.value = .failure(EkycClientError.transport("Non-HTTP response"))
                return
            }
            box.value = .success((data ?? Data(), http))
        }.resume()
        semaphore.wait()

        guard let result = box.value else {
            throw EkycClientError.transport("Request produced no result")
        }
        let (data, http) = try result.get()
        if (200...299).contains(http.statusCode) {
            return data
        }
        throw parseProblem(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), data: data)
    }

    private func parseProblem(status: Int, contentType: String?, data: Data) -> EkycApiError {
        if let ct = contentType, ct.lowercased().contains("json"), !data.isEmpty,
           let decoded = try? JSONDecoder().decode(ProblemDetails.self, from: data)
        {
            return EkycApiError(problem: decoded)
        }
        let detail = String(data: data.prefix(300), encoding: .utf8)
        return EkycApiError(problem: ProblemDetails(status: status, title: HTTPURLResponse.localizedString(forStatusCode: status), detail: detail))
    }

    private func appendTextPart(_ body: inout Data, boundary: String, name: String, value: String) {
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
        body.append(Data(value.utf8))
        body.append(Data("\r\n".utf8))
    }

    private func appendFilePart(
        _ body: inout Data,
        boundary: String,
        name: String,
        filename: String,
        contentType: String,
        data: Data
    ) {
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: \(contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n".utf8))
    }
}
