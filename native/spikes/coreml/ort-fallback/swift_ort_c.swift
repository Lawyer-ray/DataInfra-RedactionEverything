import Foundation
let apiBase = OrtGetApiBase()!
let api = apiBase.pointee.GetApi(12)!
var env: OpaquePointer? = nil
let logid = "swift_ort_spike"
let status = logid.withCString { cstr in api.pointee.CreateEnv(OrtLoggingLevel(3), cstr, &env) }
print("CreateEnv status=\(status == nil ? "ok" : "error") env=\(env != nil)")
if let env = env {
  var session: OpaquePointer? = nil
  let path = CommandLine.arguments[1]
  var opts: OpaquePointer? = nil
  _ = api.pointee.CreateSessionOptions(&opts)
  let st2 = path.withCString { cstr in api.pointee.CreateSession(env, cstr, opts, &session) }
  print("CreateSession status=\(st2 == nil ? "ok" : "error") session=\(session != nil)")
  if let session = session {
    var alloc: UnsafeMutablePointer<OrtAllocator>? = nil
    _ = api.pointee.GetAllocatorWithDefaultOptions(&alloc)
    var inName: UnsafeMutablePointer<CChar>? = nil
    _ = api.pointee.SessionGetInputName(session, 0, alloc!, &inName)
    print("input0=\(inName.map { String(cString: $0) } ?? "nil")")
  }
}
