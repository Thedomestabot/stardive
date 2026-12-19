import Foundation

// The Gemini API's generateContent request and reply, as far as Stardive uses them.
// https://ai.google.dev/api/generate-content
// Optional fields left nil are omitted from the request.

public struct GenerateRequest: Encodable, Sendable {
    public var systemInstruction: Content?
    public var contents: [Content]
    public var tools: [Tool]?
    public var toolConfig: ToolConfig?
    public var generationConfig: GenerationConfig?
}

public struct Content: Codable, Sendable, Equatable {
    public var role: String?
    public var parts: [Part]?

    public init(role: String? = nil, parts: [Part]) {
        self.role = role
        self.parts = parts
    }
}

public struct Part: Codable, Sendable, Equatable {
    public var text: String?
    public var inlineData: InlineData?
    public var functionCall: FunctionCall?
    /// True on a part that holds the model's thinking rather than its answer.
    public var thought: Bool?

    public init(text: String? = nil, inlineData: InlineData? = nil, functionCall: FunctionCall? = nil) {
        self.text = text
        self.inlineData = inlineData
        self.functionCall = functionCall
    }
}

public struct InlineData: Codable, Sendable, Equatable {
    public var mimeType: String
    /// Base64.
    public var data: String
}

public struct FunctionCall: Codable, Sendable, Equatable {
    public var name: String
    public var args: JSON?

    public init(name: String, args: JSON? = nil) {
        self.name = name
        self.args = args
    }
}

public struct Tool: Encodable, Sendable {
    public var functionDeclarations: [FunctionDeclaration]
}

public struct FunctionDeclaration: Encodable, Sendable {
    public var name: String
    public var description: String
    public var parameters: JSON?
}

public struct ToolConfig: Encodable, Sendable {
    public struct FunctionCallingConfig: Encodable, Sendable {
        /// "ANY" makes the model answer with function calls only.
        public var mode: String
    }

    public var functionCallingConfig: FunctionCallingConfig
}

public struct GenerationConfig: Encodable, Sendable {
    public struct ThinkingConfig: Encodable, Sendable {
        /// "minimal", "low", "medium" or "high" on Gemini 3 models.
        public var thinkingLevel: String?
    }

    public var temperature: Double?
    public var maxOutputTokens: Int?
    public var thinkingConfig: ThinkingConfig?
}

public struct GenerateResponse: Decodable, Sendable {
    public struct Candidate: Decodable, Sendable {
        public var content: Content?
        public var finishReason: String?
    }

    public struct PromptFeedback: Decodable, Sendable {
        public var blockReason: String?
    }

    public struct Usage: Decodable, Sendable {
        public var promptTokenCount: Int?
        public var candidatesTokenCount: Int?
        public var thoughtsTokenCount: Int?
    }

    public var candidates: [Candidate]?
    public var promptFeedback: PromptFeedback?
    public var usageMetadata: Usage?

    /// The answer's parts, without the model's thinking.
    public var answerParts: [Part] {
        (candidates?.first?.content?.parts ?? []).filter { $0.thought != true }
    }
}
