import Foundation
import CryptoKit
import Darwin

// One request / response per local connection. An app copy only addresses
// itself, so a test build or an older release cannot edit the wrong window.
enum AgentSocket {
    static let directory: String = {
        let path=Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let key=SHA256.hash(data:Data(path.utf8)).prefix(10).map{String(format:"%02x",$0)}.joined()
        return "/tmp/axiscad-\(getuid())-\(key)"
    }()
    static var path:String {directory+"/agent.sock"}
    static let offline="请在同一份 AxisCAD 中打开零件或装配体，进入「Agent」并开启「允许本机控制」。"
    static let failed="本机连接中断或超时。请先用 inspect 核对模型，再决定是否重试。"
    static let maxRequest=128*1024
    static let maxReply=4*1024*1024

    static func create() throws -> Int32 {
        let fd=socket(AF_UNIX,SOCK_STREAM,0)
        guard fd>=0 else{throw StatusError("无法创建本机连接")}
        return fd
    }

    static func address(_ action:(UnsafePointer<sockaddr>,socklen_t)->Int32)->Int32 {
        var addr=sockaddr_un()
        addr.sun_family=sa_family_t(AF_UNIX)
        addr.sun_len=UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes=Array(path.utf8)+[0]
        guard bytes.count<=MemoryLayout.size(ofValue:addr.sun_path) else{return -1}
        withUnsafeMutableBytes(of:&addr.sun_path){$0.copyBytes(from:bytes)}
        return withUnsafePointer(to:&addr){
            $0.withMemoryRebound(to:sockaddr.self,capacity:1){action($0,socklen_t(MemoryLayout<sockaddr_un>.size))}
        }
    }

    static func configure(_ fd:Int32, seconds:Int)throws {
        var uid=uid_t(),gid=gid_t(),on:Int32=1,timeout=timeval(tv_sec:seconds,tv_usec:0)
        let size=socklen_t(MemoryLayout<timeval>.size)
        guard getpeereid(fd,&uid,&gid)==0,uid==getuid(),
              setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&on,4)==0,
              setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,size)==0,
              setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,size)==0 else{throw StatusError(failed)}
    }

    static func send(_ message:Dict, to fd:Int32, limit:Int)throws {
        guard JSONSerialization.isValidJSONObject(message) else{throw StatusError("返回数据无法编码")}
        var data=try JSONSerialization.data(withJSONObject:message)
        guard data.count<=limit else{throw StatusError("传输数据过大")}
        data.append(10)
        try data.withUnsafeBytes{bytes in
            var offset=0
            while offset<bytes.count {
                let n=Darwin.write(fd,bytes.baseAddress!.advanced(by:offset),bytes.count-offset)
                if n<0 && errno==EINTR{continue}
                guard n>0 else{throw StatusError(failed)}
                offset+=n
            }
        }
    }

    static func receive(_ fd:Int32, limit:Int)throws -> Dict {
        var data=Data(),buffer=[UInt8](repeating:0,count:8192)
        while data.count<=limit {
            let n=Darwin.read(fd,&buffer,buffer.count)
            if n<0 && errno==EINTR{continue}
            guard n>0 else{throw StatusError(failed)}
            if let end=buffer[..<n].firstIndex(of:10){
                data.append(contentsOf:buffer[..<end])
                guard data.count<=limit,let message=try JSONSerialization.jsonObject(with:data) as? Dict else{
                    throw StatusError("无效的 JSON 请求")
                }
                return message
            }
            data.append(contentsOf:buffer[..<n])
        }
        throw StatusError("传输数据过大")
    }

    static func call(_ name:String, _ args:Dict, source:String)throws -> Dict {
        let fd=try create()
        defer{close(fd)}
        guard address({Darwin.connect(fd,$0,$1)})==0 else{throw StatusError(offline)}
        let longWrite=name=="export" && (args["format"]==nil || ["sldprt","sldasm"].contains(args["format"] as? String ?? ""))
        try configure(fd,seconds:longWrite ? 1860:120)
        try send(["tool":name,"arguments":args,"source":source],to:fd,limit:maxRequest)
        let result=try receive(fd,limit:maxReply)
        if let error=result["error"] as? String{throw StatusError(error)}
        return result
    }
}

final class AgentListener {
    let id=UUID()
    private let source:DispatchSourceRead
    private let lock:Int32
    private let slots=DispatchSemaphore(value:8)

    init(_ studio:Studio)throws {
        let directory=AgentSocket.directory
        let message="无法开启本机连接。请检查是否已在另一个窗口开启。"
        guard mkdir(directory,0o700)==0 || errno==EEXIST else{throw StatusError(message)}
        let lock=open(directory,O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
        var info=stat()
        guard lock>=0, fstat(lock,&info)==0, info.st_uid==getuid(),info.st_mode & 0o077==0,
              flock(lock,LOCK_EX|LOCK_NB)==0 else{
            if lock>=0{close(lock)}
            throw StatusError(message)
        }
        self.lock=lock
        let fd:Int32
        do{fd=try AgentSocket.create()}catch{close(lock);throw error}
        unlink(AgentSocket.path)
        guard AgentSocket.address({Darwin.bind(fd,$0,$1)})==0,
              chmod(AgentSocket.path,0o600)==0,listen(fd,8)==0,fcntl(fd,F_SETFL,O_NONBLOCK)==0 else{
            close(fd);close(lock);throw StatusError(message)
        }
        source=DispatchSource.makeReadSource(fileDescriptor:fd,queue:.main)
        source.setCancelHandler{close(fd)}
        source.setEventHandler{[weak self,weak studio] in
            guard let self,let studio else{return}
            let client=accept(fd,nil,nil)
            guard client>=0 else{return}
            guard self.slots.wait(timeout:.now()) == .success else{close(client);return}
            self.process(client,studio)
        }
        source.resume()
    }

    deinit {
        source.cancel()
        unlink(AgentSocket.path)
        close(lock)
    }

    // The kernel and the socket never block the UI thread. Dropping the
    // listener invalidates requests still waiting for a complete input frame.
    private func process(_ fd:Int32,_ studio:Studio) {
        let slots=self.slots
        let reply:(Dict)->Void={message in
            DispatchQueue.global().async {
                defer{close(fd);slots.signal()}
                do{try AgentSocket.send(message,to:fd,limit:AgentSocket.maxReply)}
                catch{try? AgentSocket.send(["error":error.localizedDescription],to:fd,limit:4096)}
            }
        }
        DispatchQueue.global().async { [weak self,weak studio] in
            do{
                guard fcntl(fd,F_SETFL,0)==0 else{throw StatusError(AgentSocket.failed)}
                try AgentSocket.configure(fd,seconds:5)
                let request=try AgentSocket.receive(fd,limit:AgentSocket.maxRequest)
                DispatchQueue.main.async { [weak self,weak studio] in
                    guard let self,let studio,studio.agent.listener===self else{
                        reply(["error":AgentSocket.offline]);return
                    }
                    studio.agent.execute(request,in:studio,reply:reply)
                }
            }catch{reply(["error":error.localizedDescription])}
        }
    }
}
