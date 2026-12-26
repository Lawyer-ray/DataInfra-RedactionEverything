import Foundation
let env = try OrtEnv(loggingLevel: .warning, logid: "ort_swift_spike")
let opts = try OrtSessionOptions()
let session = try OrtSession(env: env, modelPath: CommandLine.arguments[1], sessionOptions: opts)
print("swift ORT session created; inputs=\(try session.inputNames()) outputs=\(try session.outputNames())")
