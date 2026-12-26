import OnnxRuntime
var api: UnsafePointer<OrtApi>? = nil
let status = OrtGetApiBase().pointee.GetApi?(12, &api)
print("OrtGetApiBase status=\(status.map { String(cString: $0) } ?? "ok") api=\(api != nil)")
