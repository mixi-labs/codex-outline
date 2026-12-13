import AppKit
import ApplicationServices
import Foundation

typealias Object = [String: Any]
let uri = "ui://codex-outline/panel-0.3.0.html"
let mime = "text/html;profile=mcp-app"
let empty: Object = [:]
let htmlURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("panel.html")
let html = try String(contentsOf: htmlURL, encoding: .utf8)
let emptySchema: Object = ["type":"object", "properties":empty, "additionalProperties":false]
let readSchema: Object = [
    "type": "object", "properties": ["knownRevision": ["type": "string"]], "additionalProperties": false
]
let jumpSchema: Object = ["type":"object", "properties":["id":["type":"string"]], "required":["id"], "additionalProperties":false]
let panelMeta: Object = ["ui":["resourceUri":uri], "openai/ui":["entrypoints":[["type":"thread"]]]]
let appOnly: Object = ["ui":["visibility":["app"]]]
let tools: [Object] = [
    ["name":"open_outline","title":"当前回答大纲","description":"打开当前回答的标题导航。","inputSchema":emptySchema,"_meta":panelMeta],
    ["name":"read_outline","description":"读取前台 Codex 会话当前轮次的提问和回答标题。","inputSchema":readSchema,"_meta":appOnly,
     "annotations":["readOnlyHint":true,"openWorldHint":false]],
    ["name":"jump_to_heading","description":"定位到当前回答中的指定标题。","inputSchema":jumpSchema,"_meta":appOnly,
     "annotations":["destructiveHint":false,"openWorldHint":false]]
]

let worker = DispatchQueue(label: "local.codexoutline.worker", qos: .userInitiated)
func submitRefresh(complete: @escaping () -> Void) {
    worker.async {
        autoreleasepool { store.refreshFromEvent() }
        DispatchQueue.main.async { complete() }
    }
}
let scheduler = RefreshScheduler(submit: submitRefresh)
let monitor = EventMonitor(scheduler: scheduler)
let store = OutlineStore(monitor: monitor)

struct RPCError: Error {
    let code: Int
    let message: String
    init(_ code: Int,_ message: String) {self.code = code; self.message = message}
}
let resource: Object = ["uri":uri,"name":"Codex Outline","mimeType":mime]
func handle(_ method: String,_ p: Object) throws -> Object {
    switch method {
    case "initialize":
        let requested = p["protocolVersion"] as? String ?? ""
        let supported = ["2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
        return ["protocolVersion":supported.contains(requested) ? requested : supported[0],
                "capabilities":["tools":empty, "resources":empty], "serverInfo":["name":"codex-outline","version":"0.3.0"]]
    case "ping": return empty
    case "tools/list": return ["tools":tools]
    case "resources/list": return ["resources":[resource]]
    case "resources/templates/list": return ["resourceTemplates":[Object]()]
    case "resources/read":
        guard p["uri"] as? String == uri else { throw RPCError(-32602,"Unknown resource") }
        return ["contents":[["uri":uri,"mimeType":mime,"text":html]]]
    case "tools/call":
        let args = p["arguments"] as? Object ?? empty
        var data = empty
        switch p["name"] as? String {
        case "open_outline": break
        case "read_outline":
            if let known = args["knownRevision"], !(known is String) {
                throw RPCError(-32602, "Invalid revision")
            }
            data = store.read(knownRevision: args["knownRevision"] as? String)
        case "jump_to_heading":
            guard let id = args["id"] as? String, UUID(uuidString:id) != nil else {throw RPCError(-32602,"Invalid heading id")}
            data = store.read(jump: id)
        default: throw RPCError(-32602,"Unknown tool")
        }
        return ["content":[Object](), "_meta":["outline":data]]
    default: throw RPCError(-32601,"Unknown method")
    }
}
func respond(to line: String) {
    var response: Object = ["jsonrpc":"2.0","id":NSNull()]
    do {
        guard let input = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object,
              input["jsonrpc"] as? String == "2.0", let method = input["method"] as? String else {
            throw RPCError(-32600,"Invalid request")
        }
        guard let id = input["id"] else {return}
        response["id"] = id
        response["result"] = try handle(method,input["params"] as? Object ?? empty)
    } catch let e as RPCError {
        response["error"] = ["code":e.code,"message":e.message] as Object
    } catch {
        response["error"] = ["code":-32700,"message":"Invalid JSON"] as Object
    }
    if let data = try? JSONSerialization.data(withJSONObject:response) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
}

// Reading stdin must never block the observer run loop. Backpressure on
// this thread keeps responses ordered and bounds the number of pending reads.
DispatchQueue.global(qos: .userInitiated).async {
    while let line = readLine() {
        worker.sync { autoreleasepool { respond(to: line) } }
    }
    DispatchQueue.main.async {
        monitor.stop()
        CFRunLoopStop(CFRunLoopGetMain())
    }
}
CFRunLoopRun()
