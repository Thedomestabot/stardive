import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Gemini models offered in Settings. Every one is on Google AI Studio's free tier, and each
/// has its own free quota, so Flash-Lite still answers when Flash is rate limited.
public enum GeminiModel: String, CaseIterable, Sendable {
    case flash = "gemini-3.8-flash"
    case flash36 = "gemini-3.6-flash"
    case flashLite = "gemini-3.5-flash-lite"

    public var title: String {
        switch self {
        case .flash: "Gemini 3.8 Flash"
        case .flash36: "Gemini 3.6 Flash"
        case .flashLite: "Gemini 3.5 Flash-Lite"
        }
    }

    public var blurb: String {
        switch self {
        case .flash: "Smartest free model. Best for most tasks."
        case .flash36: "Previous Flash. A backup with its own quota."
        case .flashLite: "Fastest and lightest. Good for simple taps."
        }
    }
}

public enum GeminiError: Error, Equatable, CustomStringConvertible {
    /// Google refused the key: wrong, deleted, or for a project without the API.
    case badKey
    /// Free-tier (or paid) quota used up for now. `retryAfter` is Google's hint, in seconds.
    case rateLimited(retryAfter: Double?)
    /// The model id is not offered to this key.
    case modelNotFound(String)
    /// Google refused the request itself; the message is Google's.
    case badRequest(String)
    /// A 5xx from Google.
    case server(Int, String)
    /// Couldn't reach Google.
    case network(String)
    /// The reply held no action. `reason` is the finish or block reason when there was one.
    case noAnswer(reason: String)

    public var description: String {
        switch self {
        case .badKey: "Google rejected the API key. Check it in Settings."
        case .rateLimited: "Gemini's free quota is used up for now. Wait a minute, or pick another model in Settings."
        case .modelNotFound(let model): "\(model) isn't available to this key. Pick another model in Settings."
        case .badRequest(let message): "Gemini refused the request: \(message)"
        case .server(let status, _): "Gemini is having trouble (HTTP \(status)). Try again shortly."
        case .network(let detail): "Couldn't reach Gemini: \(detail)"
        case .noAnswer(let reason): reason.isEmpty ? "Gemini didn't answer with an action." : "Gemini didn't answer with an action (\(reason))."
        }
    }

    /// Worth asking again, or asking another model.
    public var isTransient: Bool {
        switch self {
        case .rateLimited, .server, .network, .noAnswer: true
        case .badKey, .modelNotFound, .badRequest: false
        }
    }
}

/// Calls Google AI Studio's Gemini API with an API key from aistudio.google.com/apikey.
public struct GeminiClient: Sendable {
    public static let baseURL = URL(string: "https://generativelanguage.googleapis.com/v1beta/")!

    public var apiKey: String
    public var model: String
    public var timeout: TimeInterval
    private let session: URLSession

    public init(apiKey: String, model: String, timeout: TimeInterval = 30, session: URLSession? = nil) {
        self.apiKey = apiKey
        self.model = model
        self.timeout = timeout
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = timeout
            configuration.timeoutIntervalForResource = timeout
            self.session = URLSession(configuration: configuration)
        }
    }

    public func urlRequest(for body: GenerateRequest) throws -> URLRequest {
        let url = Self.baseURL.appendingPathComponent("models/\(model):generateContent")
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    public func generate(_ body: GenerateRequest) async throws -> GenerateResponse {
        let request = try urlRequest(for: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw GeminiError.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Self.error(status: status, body: data, model: model) }
        do {
            return try JSONDecoder().decode(GenerateResponse.self, from: data)
        } catch {
            throw GeminiError.noAnswer(reason: "unreadable reply")
        }
    }

    /// The error for a reply other than 200, from Google's `{"error": {code, message, status, details}}`.
    public static func error(status: Int, body: Data, model: String) -> GeminiError {
        struct Envelope: Decodable {
            struct Detail: Decodable {
                let message: String?
                let status: String?
                let details: [JSON]?
            }
            let error: Detail
        }
        let detail = (try? JSONDecoder().decode(Envelope.self, from: body))?.error
        let message = detail?.message ?? String(decoding: body.prefix(200), as: UTF8.self)
        let reasons = (detail?.details ?? []).compactMap { $0["reason"]?.stringValue }
        switch status {
        case 400 where reasons.contains("API_KEY_INVALID") || message.localizedCaseInsensitiveContains("API key not valid"):
            return .badKey
        case 401, 403:
            return .badKey
        case 404:
            return .modelNotFound(model)
        case 429:
            let delay = (detail?.details ?? []).compactMap { $0["retryDelay"]?.stringValue }.first
            return .rateLimited(retryAfter: delay.flatMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) })
        case 500...599:
            return .server(status, message)
        default:
            return .badRequest(message)
        }
    }

    public enum KeyCheck: Equatable, Sendable {
        case accepted, rejected, limited, unavailable, offline

        public var message: String {
            switch self {
            case .accepted: "Key works. You're set."
            case .rejected: "Google rejected this key. Copy it again from AI Studio."
            case .limited: "Too many requests. Try again in a minute."
            case .unavailable: "Couldn't check the key right now. Try again later."
            case .offline: "Couldn't connect. Check your internet connection."
            }
        }
    }

    /// Checks a key by listing models, which costs no quota and sends no screenshots.
    public static func check(key: String) async -> KeyCheck {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"), timeoutInterval: 10)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return checkResult(status: status, body: data)
        } catch {
            return .offline
        }
    }

    public static func checkResult(status: Int, body: Data) -> KeyCheck {
        switch status {
        case 200:
            let json = try? JSONDecoder().decode(JSON.self, from: body)
            if case .array? = json?["models"] { return .accepted }
            return .unavailable
        case 400, 401, 403: return .rejected
        case 429: return .limited
        default: return .unavailable
        }
    }
}
