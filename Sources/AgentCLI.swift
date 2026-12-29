import Foundation
import SwiftUI

// Use the signed app executable for both transports. Entering either console
// mode must happen before SwiftUI starts or opens a second document window.
@main enum AxisMain {
    @MainActor static func main(){
        let args=Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "--mcp": AgentConsole.serve()
        case "--cli": AgentConsole.command(Array(args.dropFirst()))
        default: AxisApp.main()
        }
    }
}

enum AgentConsole {
    static var executable:String{Bundle.main.executableURL?.standardizedFileURL.path ?? CommandLine.arguments[0]}
    static var commandLine:String{"'"+executable.replacingOccurrences(of:"'",with:"'\\''")+"' --cli"}
    static var configuration:Dict{["mcpServers":["axiscad":["command":executable,"args":["--mcp"]]]]}
    static var codexConfiguration:String{"[mcp_servers.axiscad]\ncommand = "+json(executable)+"\nargs = [\"--mcp\"]"}
    static var definitions:[Dict]{AgentTool.all.map(\.definition)}
    static func json(_ value:Any)->String {
        guard let data=try? JSONSerialization.data(withJSONObject:value,options:[.fragmentsAllowed,.withoutEscapingSlashes,.sortedKeys]) else{return "null"}
        return String(decoding:data,as:UTF8.self)
    }
    static func write(_ value:Dict,to file:FileHandle = .standardOutput) {
        file.write(Data((json(value)+"\n").utf8))
    }
    private static func object(_ line:String)throws -> Dict {
        guard line.utf8.count<=AgentSocket.maxRequest,let obj=try JSONSerialization.jsonObject(with:Data(line.utf8)) as? Dict else{
            throw StatusError("需要 JSON 对象，最大 128 KiB")
        }
        return obj
    }
    static func command(_ args:[String]) {
        do {
            switch args.first {
            case nil,"help","--help","-h":
                print("""
                AxisCAD — enable Agent in an open part or assembly first.
                --cli tools                   JSON tool schemas
                --cli config                  MCP client JSON
                --cli <tool> [JSON | --key value ...]
                --cli run                     Read one {"tool":"…","arguments":{…}} per line from stdin. Stop at first error.
                --mcp                         MCP server on stdio
                """)
                for t in AgentTool.all {print("  "+t.name+"  "+t.description)}
            case "tools": write(["tools":definitions])
            case "config": write(configuration)
            case "run":
                var revision:String?
                while let line=readLine(){
                    if line.trimmingCharacters(in:.whitespaces).isEmpty{continue}
                    let row=try object(line)
                    guard let tool=row["tool"] as? String,let input=(row["arguments"] ?? Dict()) as? Dict,
                          Set(row.keys).isSubset(of:["tool","arguments"]) else{throw StatusError("每行需要 tool 和可选的 arguments")}
                    if revision != nil{Thread.sleep(forTimeInterval:0.45)}
                    var args=input
                    if args["revision"]==nil{args["revision"]=revision}
                    let result=try AgentSocket.call(tool,args,source:"CLI")
                    revision=result["revision"] as? String
                    write(result)
                }
            case let name?:
                guard let tool=AgentTool.all.first(where:{$0.name==name}) else{throw StatusError("未知命令，请使用 --cli help")}
                var values=Dict()
                if args.count==2{values=try object(args[1])}
                else{
                    guard args.count%2==1 else{throw StatusError("参数应为 --key value")}
                    for i in stride(from:1,to:args.count,by:2) {
                        let key=String(args[i].dropFirst(2)),value=args[i+1]
                        guard args[i].hasPrefix("--"),let field=tool.fields[key],values[key]==nil else{throw StatusError("无效或重复的参数 "+args[i])}
                        if field["type"] as? String=="string"{values[key]=value}
                        else{values[key]=try JSONSerialization.jsonObject(with:Data(value.utf8),options:.fragmentsAllowed)}
                    }
                }
                write(try AgentSocket.call(name,values,source:"CLI"))
            }
        }catch{write(["error":error.localizedDescription],to:.standardError);exit(1)}
    }

    // The initialized stdio session and per-request metadata use the same tools.
    private static let modern="2026-07-28"
    private static let legacy=["2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
    private static let prefix="io.modelcontextprotocol/"
    private static let info=["name":"axiscad","version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "local"]
    private static let capabilities:Dict=["tools":Dict()]
    private static let instructions="Enable Agent in the current AxisCAD document. Call inspect first and pass revision on subsequent calls. Each mutation is one visible undoable step. Units: mm and degrees."

    static func serve() {
        var session:String?
        while let line=readLine(){
            autoreleasepool {
                guard line.utf8.count<=AgentSocket.maxRequest,
                      let value=try? JSONSerialization.jsonObject(with:Data(line.utf8),options:.fragmentsAllowed) else{
                    write(["jsonrpc":"2.0","id":NSNull(),"error":["code":-32700,"message":"Parse error"]]);return
                }
                let msg=value as? Dict ?? [:]
                let id=msg["id"] ?? NSNull()
                func fail(_ code:Int,_ message:String,_ data:Dict?=nil){
                    var error:Dict=["code":code,"message":message]
                    error["data"]=data
                    write(["jsonrpc":"2.0","id":id,"error":error])
                }
                guard msg["jsonrpc"] as? String=="2.0",let method=msg["method"] as? String else{
                    fail(-32600,"Invalid Request");return
                }
                // Notifications have no response and can never mutate the model.
                guard msg["id"] != nil else{return}
                guard id is String || (id is Int && CFGetTypeID(id as CFTypeRef) != CFBooleanGetTypeID()) else{
                    fail(-32600,"Invalid request ID");return
                }
                guard let params=(msg["params"] ?? Dict()) as? Dict else{fail(-32602,"Invalid params");return}
                let meta=params["_meta"] as? Dict ?? [:]
                let version=meta[prefix+"protocolVersion"] as? String
                let current=version != nil || (session==nil && method != "initialize")
                func result(_ payload:Dict){
                    var fields=payload
                    if current {
                        fields["resultType"]="complete"
                        fields["_meta"]=[prefix+"serverInfo":info]
                    }
                    write(["jsonrpc":"2.0","id":id,"result":fields])
                }
                if method=="initialize" {
                    guard let requested=params["protocolVersion"] as? String,
                          params["clientInfo"] is Dict,params["capabilities"] is Dict else{fail(-32602,"Invalid initialize params");return}
                    let selected=legacy.contains(requested) ? requested:legacy[0]
                    session=selected
                    result(["protocolVersion":selected,"capabilities":capabilities,"serverInfo":info,"instructions":instructions])
                    return
                }
                if current {
                    guard let version else{fail(-32602,"Missing protocol version or initialize");return}
                    guard version==modern else{
                        fail(-32022,"Unsupported protocol version",["requested":version,"supported":[modern]+legacy]);return
                    }
                    guard meta[prefix+"clientCapabilities"] is Dict else{fail(-32602,"Missing client capabilities");return}
                }
                switch method {
                case "server/discover" where current:
                    result(["capabilities":capabilities,"supportedVersions":[modern]+legacy,"instructions":instructions])
                case "ping":result([:])
                case "tools/list":result(["tools":definitions])
                case "tools/call":
                    guard let name=params["name"] as? String,AgentTool.all.contains(where:{$0.name==name}),
                          let args=(params["arguments"] ?? Dict()) as? Dict else{fail(-32602,"Unknown tool or invalid arguments");return}
                    do {
                        let value=try AgentSocket.call(name,args,source:"MCP")
                        var reply:Dict=["content":[["type":"text","text":json(value)]],"isError":false]
                        if current || (session ?? "") >= "2025-06-18"{reply["structuredContent"]=value}
                        result(reply)
                    }catch{
                        result(["content":[["type":"text","text":error.localizedDescription]],"isError":true])
                    }
                default:fail(-32601,"Method not found")
                }
            }
        }
    }
}
