import AppKit
import ApplicationServices
import Foundation

typealias Object = [String: Any]
let uri = "ui://codex-outline/panel-0.5.0.html"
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
var clientLanguage = ClientLanguage()
func tools(in language: Language) -> [Object] {
    [
        ["name":"open_outline", "title":language.text("Outline", "大纲"),
         "description":language.text("Open the outline for the current answer.", "打开当前回答的标题导航。"),
         "inputSchema":emptySchema, "_meta":panelMeta],
        ["name":"read_outline",
         "description":language.text("Read the current question and answer headings in Codex.", "读取前台 Codex 会话当前轮次的提问和回答标题。"),
         "inputSchema":readSchema, "_meta":appOnly, "annotations":["readOnlyHint":true,"openWorldHint":false]],
        ["name":"jump_to_heading",
         "description":language.text("Jump to a heading in the current answer.", "定位到当前回答中的指定标题。"),
         "inputSchema":jumpSchema, "_meta":appOnly, "annotations":["destructiveHint":false,"openWorldHint":false]]
    ]
}

let worker = DispatchQueue(label: "local.codexoutline.worker", qos: .userInitiated)
let desktop = DesktopLanguage(queue: worker)
var listedLanguage: Language?
func refresh(contextChanged: Bool) {
    worker.async { store.refreshFromEvent(contextChanged: contextChanged) }
}
func expireLease() {
    worker.async { store.expire() }
}
let scheduler = RefreshScheduler { refresh(contextChanged: false) }
let monitor = EventMonitor(scheduler: scheduler, contextChanged: { refresh(contextChanged: true) },
                           expired: expireLease)
let store = OutlineStore(queue: worker, monitor: monitor)

struct RPCError: Error {
    let code: Int
    let message: String
    init(_ code: Int,_ message: String) {self.code = code; self.message = message}
}
let resource: Object = ["uri":uri,"name":"Codex Outline","mimeType":mime]
func handle(_ method: String, _ p: Object, reply: @escaping (Object) -> Void) throws -> Object? {
    let system = Language.system()
    if method == "initialize" || method == "tools/list" { desktop.refresh() }
    let language = clientLanguage.resolve(method: method, params: p, system: system, desktop: desktop.current)
    switch method {
    case "initialize":
        listedLanguage = nil
        let requested = p["protocolVersion"] as? String ?? ""
        let supported = ["2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
        return ["protocolVersion":supported.contains(requested) ? requested : supported[0],
                "capabilities":["tools":["listChanged":true] as Object, "resources":empty], "serverInfo":["name":"codex-outline","version":"0.5.0"]]
    case "ping": return empty
    case "tools/list":
        listedLanguage = language
        return ["tools":tools(in: language)]
    case "resources/list": return ["resources":[resource]]
    case "resources/templates/list": return ["resourceTemplates":[Object]()]
    case "resources/read":
        guard p["uri"] as? String == uri else { throw RPCError(-32602,language.text("Unknown resource", "未知资源")) }
        // Only the two enum values can enter the HTML.
        let panel = html.replacingOccurrences(of: #"<html lang="en" data-system-language="en">"#,
            with: #"<html lang="\#(language.rawValue)" data-system-language="\#(system.rawValue)">"#)
        return ["contents":[["uri":uri,"mimeType":mime,"text":panel]]]
    case "tools/call":
        let args = p["arguments"] as? Object ?? empty
        func result(_ data: Object) -> Object {
            let meta: Object = ["outline":data, "language":language.rawValue, "systemLanguage":system.rawValue]
            return ["content":[Object](), "_meta":meta]
        }
        switch p["name"] as? String {
        case "open_outline": return result(empty)
        case "read_outline":
            if let known = args["knownRevision"], !(known is String) {
                throw RPCError(-32602, language.text("Invalid revision", "无效的大纲版本"))
            }
            return result(store.read(knownRevision: args["knownRevision"] as? String))
        case "jump_to_heading":
            guard let id = args["id"] as? String, UUID(uuidString:id) != nil else {throw RPCError(-32602,language.text("Invalid heading id", "无效的标题 ID"))}
            store.jump(id: id) { reply(result($0)) }
            return nil
        default: throw RPCError(-32602,language.text("Unknown tool", "未知工具"))
        }
    default: throw RPCError(-32601,language.text("Unknown method", "未知方法"))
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
        guard let result = try handle(method, input["params"] as? Object ?? empty, reply: { result in
            writeMessage(["jsonrpc":"2.0", "id":id, "result":result])
        }) else { return }
        response["result"] = result
    } catch let e as RPCError {
        response["error"] = ["code":e.code,"message":e.message] as Object
    } catch {
        response["error"] = ["code":-32700,"message":"Invalid JSON"] as Object
    }
    writeMessage(response)
}

func writeMessage(_ message: Object) {
    if let data = try? JSONSerialization.data(withJSONObject:message) {
        FileHandle.standardOutput.write(data + Data([10]))
    }
}

desktop.onChange = {
    guard let previous = listedLanguage else { return }
    let current = clientLanguage.resolve(method: "tools/list", params: empty,
                                         system: Language.system(), desktop: desktop.current)
    guard previous != current else { return }
    listedLanguage = current
    writeMessage(["jsonrpc":"2.0", "method":"notifications/tools/list_changed"])
}

// Serialize MCP state and stdout. A jump replies by ID after AX validation.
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
