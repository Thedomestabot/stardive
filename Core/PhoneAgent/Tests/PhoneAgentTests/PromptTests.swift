import Foundation
import StardiveProtocol
import XCTest
@testable import PhoneAgent

final class PromptTests: XCTestCase {
    let screen = Observation(
        jpeg: Data([0xFF, 0xD8, 0xFF]), width: 400, height: 800,
        elements: [
            ScreenElement(index: 1, kind: "Button", label: "Send", x: 300, y: 700, width: 80, height: 40),
            ScreenElement(index: 2, kind: "TextField", label: "Message", x: 20, y: 700, width: 260, height: 40),
        ],
        appBundleID: "com.apple.MobileSMS", keyboardVisible: true)

    func testRequestCarriesToolsImageAndForcedCalls() throws {
        let request = Prompt.request(for: PlanRequest(instruction: "text mom hi", observation: screen),
                                     thinkingLevel: "low", sendsScreenshot: true)
        let json = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(json["toolConfig"]?["functionCallingConfig"]?["mode"], "ANY")
        XCTAssertEqual(json["generationConfig"]?["thinkingConfig"]?["thinkingLevel"], "low")
        guard case .array(let parts)? = json["contents"].flatMap({ if case .array(let c) = $0 { c.first } else { nil } })?["parts"] else {
            return XCTFail("no parts")
        }
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[1]["inlineData"]?["mimeType"], "image/jpeg")
        XCTAssertEqual(parts[1]["inlineData"]?["data"]?.stringValue, Data([0xFF, 0xD8, 0xFF]).base64EncodedString())
        guard case .array(let tools)? = json["tools"], case .array(let declarations)? = tools.first?["functionDeclarations"] else {
            return XCTFail("no tools")
        }
        XCTAssertEqual(declarations.compactMap { $0["name"]?.stringValue },
                       ["tap_element", "tap_point", "type_text", "swipe", "open_app", "go_home", "wait", "finish"])
        // go_home has no parameters, which must be omitted rather than null.
        XCTAssertNil(declarations[5]["parameters"])
    }

    func testNoThinkingConfigWhenUnset() throws {
        let request = Prompt.request(for: PlanRequest(instruction: "x", observation: screen), thinkingLevel: nil, sendsScreenshot: false)
        let json = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(request))
        XCTAssertNil(json["generationConfig"]?["thinkingConfig"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(request), as: UTF8.self).contains("inlineData"))
    }

    func testUserTextListsElementsOnThousandScaleAndHistory() {
        let text = Prompt.userText(for: PlanRequest(
            instruction: "text mom hi", observation: screen,
            history: [CompletedStep(action: .open(app: "Messages"))], step: 2, maxSteps: 25))
        XCTAssertTrue(text.contains("Request: text mom hi"))
        XCTAssertTrue(text.contains("[1] Button \"Send\" (850, 900)"))
        XCTAssertTrue(text.contains("1. opened Messages: ok"))
        XCTAssertTrue(text.contains("Keyboard: shown"))
        XCTAssertTrue(text.contains("Step 2 of at most 25"))
    }

    func testFunctionCallsBecomeActions() throws {
        let reply = """
        {"candidates":[{"content":{"role":"model","parts":[
          {"text":"thinking...","thought":true},
          {"functionCall":{"name":"tap_element","args":{"element":2}}},
          {"functionCall":{"name":"type_text","args":{"text":"hi","submit":true,"risky":true}}},
          {"functionCall":{"name":"tap_point","args":{"x":500,"y":"250"}}},
          {"functionCall":{"name":"swipe","args":{"direction":"UP"}}},
          {"functionCall":{"name":"nonsense","args":{}}},
          {"functionCall":{"name":"go_home"}},
          {"functionCall":{"name":"finish","args":{"summary":"Sent."}}}
        ]},"finishReason":"STOP"}]}
        """
        let response = try JSONDecoder().decode(GenerateResponse.self, from: Data(reply.utf8))
        let actions = try Prompt.actions(from: response, observation: screen)
        XCTAssertEqual(actions, [
            PlannedAction(.tap(element: 2)),
            PlannedAction(.type(text: "hi")),
            PlannedAction(.enter, risky: true),
            PlannedAction(.tapPoint(x: 200, y: 200)),
            PlannedAction(.swipe(.up)),
            PlannedAction(.home),
            PlannedAction(.done(summary: "Sent.")),
        ])
    }

    func testTapPointIsClampedOnScreen() {
        let point = Prompt.points(1200, -5, in: screen)
        XCTAssertEqual(point.x, 400)
        XCTAssertEqual(point.y, 0)
    }

    func testTextOnlyReplyFinishesAndEmptyReplyFails() throws {
        let text = try JSONDecoder().decode(GenerateResponse.self, from: Data(#"{"candidates":[{"content":{"parts":[{"text":"I can't do that."}]}}]}"#.utf8))
        XCTAssertEqual(try Prompt.actions(from: text, observation: screen), [PlannedAction(.done(summary: "I can't do that."))])
        let empty = try JSONDecoder().decode(GenerateResponse.self, from: Data(#"{"candidates":[{"finishReason":"MALFORMED_FUNCTION_CALL"}]}"#.utf8))
        XCTAssertThrowsError(try Prompt.actions(from: empty, observation: screen)) {
            XCTAssertEqual($0 as? GeminiError, .noAnswer(reason: "MALFORMED_FUNCTION_CALL"))
        }
        let blocked = try JSONDecoder().decode(GenerateResponse.self, from: Data(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#.utf8))
        XCTAssertThrowsError(try Prompt.actions(from: blocked, observation: screen))
    }
}

final class GeminiClientTests: XCTestCase {
    func testRequestUsesKeyHeaderAndModelPath() throws {
        let client = GeminiClient(apiKey: "secret", model: "gemini-3.8-flash")
        let request = try client.urlRequest(for: Prompt.request(
            for: PlanRequest(instruction: "x", observation: Observation(jpeg: nil, width: 1, height: 1, elements: [])),
            thinkingLevel: nil, sendsScreenshot: false))
        XCTAssertEqual(request.url?.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "secret")
        XCTAssertFalse(request.url!.absoluteString.contains("secret"))
        XCTAssertEqual(request.httpMethod, "POST")
    }

    func testErrorsFromGoogle() {
        func error(_ status: Int, _ body: String) -> GeminiError {
            GeminiClient.error(status: status, body: Data(body.utf8), model: "m")
        }
        XCTAssertEqual(error(400, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID"}]}}"#), .badKey)
        XCTAssertEqual(error(429, #"{"error":{"code":429,"message":"Quota exceeded","status":"RESOURCE_EXHAUSTED","details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"17s"}]}}"#), .rateLimited(retryAfter: 17))
        XCTAssertEqual(error(429, "nope"), .rateLimited(retryAfter: nil))
        XCTAssertEqual(error(404, "{}"), .modelNotFound("m"))
        XCTAssertEqual(error(503, #"{"error":{"message":"overloaded"}}"#), .server(503, "overloaded"))
        XCTAssertEqual(error(400, #"{"error":{"message":"Thinking level is not supported"}}"#), .badRequest("Thinking level is not supported"))
    }

    func testKeyCheck() {
        XCTAssertEqual(GeminiClient.checkResult(status: 200, body: Data(#"{"models":[{"name":"models/gemini-3.8-flash"}]}"#.utf8)), .accepted)
        XCTAssertEqual(GeminiClient.checkResult(status: 200, body: Data("<html>login</html>".utf8)), .unavailable)
        XCTAssertEqual(GeminiClient.checkResult(status: 400, body: Data()), .rejected)
        XCTAssertEqual(GeminiClient.checkResult(status: 429, body: Data()), .limited)
    }
}
