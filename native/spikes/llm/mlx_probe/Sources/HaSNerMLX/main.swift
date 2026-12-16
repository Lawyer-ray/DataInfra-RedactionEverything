import Foundation
import HuggingFace
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

@main
struct HaSNerMLX {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            FileHandle.standardError.write("usage: HaSNerMLX <prompt-file> [model-id]\n".data(using: .utf8)!)
            exit(2)
        }
        let prompt = try String(contentsOfFile: args[1], encoding: .utf8)
        let modelId = args.count >= 3 ? args[2] : "xuanwulab/HaS_Text_0209_0.6B"

        let config = ModelConfiguration(id: modelId)
        let t0 = Date()
        let container = try await #huggingFaceLoadModelContainer(configuration: config)
        let loadMs = Date().timeIntervalSince(t0) * 1000

        var params = GenerateParameters()
        params.temperature = 0.0
        params.topP = 0.6
        params.maxTokens = 1271

        let session = ChatSession(container, generateParameters: params)
        let t1 = Date()
        let answer = try await session.respond(to: prompt)
        let callMs = Date().timeIntervalSince(t1) * 1000

        FileHandle.standardError.write(
            "load_ms=\(Int(loadMs)) call_ms=\(Int(callMs))\n".data(using: .utf8)!)
        print(answer)
    }
}
