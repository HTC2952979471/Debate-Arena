import Foundation

enum Service: String, CaseIterable, Codable {
    case api = "兼容 API", codex = "ChatGPT · Codex", shared = "沿用正方配置"
}
struct Endpoint:Codable,Equatable {
    // Keys must never enter defaults or preset metadata.
    enum CodingKeys:String,CodingKey {case service,base,model,backup}
    var service = Service.api
    var base = ""
    var model = ""
    var key = ""
    var backup = ""
    var label:String { service == .codex ? "ChatGPT · Codex" : (model.isEmpty ? "兼容 API" : model) }

    func request(_ text:String) throws -> URLRequest {
        let address=base.trimmingCharacters(in:.whitespacesAndNewlines)
        guard service == .api, var c=URLComponents(string:address),
              let host=c.host,!host.isEmpty,c.user==nil,c.password==nil,c.query==nil,c.fragment==nil,
              c.scheme=="https" || (c.scheme=="http" && ["localhost","127.0.0.1","[::1]"].contains(host)) else {
            throw Issue("请填 HTTPS 接口地址，不含账号、参数或密钥。仅本机回环地址允许 HTTP。")
        }
        let id=model.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !id.isEmpty,id.count<=160,id.rangeOfCharacter(from:.newlines)==nil else {throw Issue("请填写模型 ID。")}
        while c.path.hasSuffix("/") { c.path.removeLast() }
        if !c.path.hasSuffix("/chat/completions") {c.path += "/chat/completions"}
        guard let url=c.url else {throw Issue("无法识别接口地址。")}
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:180)
        req.httpMethod="POST"
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        let token=key.trimmingCharacters(in:.whitespacesAndNewlines)
        guard token.rangeOfCharacter(from:.controlCharacters)==nil else{throw Issue("密钥包含无效字符。")}
        if !token.isEmpty {req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")}
        req.httpBody=try JSONSerialization.data(withJSONObject:["model":id,"messages":[["role":"user","content":text]],"stream":false])
        return req
    }

    static func parse(_ data:Data,status:Int)throws ->String {
        switch status {
        case 200..<300: break
        case 401,403:throw Issue("接口拒绝访问，请检查密钥和模型权限。")
        case 503:throw Issue("服务暂不可用（503），请稍后重试。")
        case 429:throw Issue("接口限流或额度不足，请稍后继续。")
        case 300..<400:throw Issue("接口返回重定向，未转发密钥。请使用最终地址。")
        default:throw Issue("接口返回 HTTP \(status)，请检查地址与模型 ID。")
        }
        struct Body:Decodable {
            struct Choice:Decodable {
                struct Message:Decodable {let content:String}
                let message:Message
                let finish_reason:String?
            }
            let choices:[Choice]
        }
        guard let choice=(try? JSONDecoder().decode(Body.self,from:data))?.choices.first,
              choice.finish_reason==nil || choice.finish_reason=="stop" else {
            throw Issue("回复不完整或格式不兼容。需要 Chat Completions 文字接口。")
        }
        let text=choice.message.content.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.count<=5000 else{throw Issue("模型回复为空或过长。")}
        return text
    }
    static func retryAfter(_ header:String?,now:Date=Date())->TimeInterval {
        guard let raw=header?.trimmingCharacters(in:.whitespacesAndNewlines) else{return 0}
        if let seconds=Double(raw),seconds.isFinite {return max(0,seconds)}
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX")
        f.timeZone=TimeZone(secondsFromGMT:0)
        f.dateFormat="EEE, dd MMM yyyy HH:mm:ss zzz"
        return max(0,f.date(from:raw)?.timeIntervalSince(now) ?? 0)
    }

    @MainActor func run(_ ticket:Ticket,progress:(String)->Void) async throws ->(String,String) {
        let config=URLSessionConfiguration.ephemeral
        config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.urlCache=nil
        config.timeoutIntervalForResource=210
        #if DEBATE_SIMULATION
        config.protocolClasses=[TestTransport.self]
        #endif
        let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        let other=backup.trimmingCharacters(in:.whitespacesAndNewlines)
        let useBackup = !other.isEmpty && other != model.trimmingCharacters(in:.whitespacesAndNewlines)
        var target=self
        for attempt in 0...(useBackup ? 4 : 3) {
            try Task.checkCancellation()
            if attempt==4 {target.model=other}
            let req=try target.request(ticket.directPrompt)
            progress("正在请求 "+ticket.player.rawValue+" · "+target.label+(attempt==4 ? "（备用）" : ""))
            let pair:(Data,URLResponse)
            do {pair=try await session.data(for:req)}
            catch {throw Issue("请求中断，请检查网络及接口。继续会重新请求，可能再次计费。")}
            try Task.checkCancellation()
            let response=pair.1 as? HTTPURLResponse
            let code=response?.statusCode ?? 0
            guard code==503 else {
                return (try Self.parse(pair.0,status:code),target.label)
            }
            guard attempt < 3 || (attempt==3 && useBackup) else {
                throw Issue(ticket.player.rawValue+" · "+target.label+" 暂不可用（503）。本轮已保留，可稍后继续，或在「配置模型」换模型再继续。")
            }
            let server=Self.retryAfter(response?.value(forHTTPHeaderField:"Retry-After"))
            guard server<=120 else {
                throw Issue("503 · 服务端要求等待超过两分钟。已暂停，请按服务端提示稍后继续。")
            }
            let delay=max(server,Double(2 << attempt))+Double.random(in:0...0.8)
            let action=attempt==3 ? "切换至备用模型 "+other : "重试（第 \(attempt+1)/3 次）"
            progress("\(ticket.player.rawValue) · \(target.label) 暂不可用（503），约 \(Int(ceil(delay))) 秒后"+action)
            #if DEBATE_SIMULATION
            try await Task.sleep(nanoseconds:30_000_000)
            #else
            try await Task.sleep(nanoseconds:UInt64(delay*1_000_000_000))
            #endif
        }
        throw Issue("模型暂不可用，已保留本轮。")
    }

}
private final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){completionHandler(nil)}
}
struct Connections:Codable,Equatable {
    var first=Endpoint()
    var second=Endpoint(service:.shared)
    var judge=Endpoint(service:.shared)
    func resolved(_ p:Player)->Endpoint {
        let e=p == .negative ? second : p == .referee ? judge : first
        return e.service == .shared ? first : e
    }
    func validate()throws {
        for p in Player.roles {
            let e=resolved(p)
            if e.service == .codex {
                guard FileManager.default.isExecutableFile(atPath:Summary.tool) else {throw Issue("未找到 ChatGPT 内置 Codex。可以改用兼容 API。")}
            } else {
                do {
                    _=try e.request("检查")
                    if !e.backup.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        var other=e;other.model=e.backup;_=try other.request("检查")
                    }
                }catch {throw Issue(p.rawValue+" · "+error.localizedDescription)}
            }
        }
    }
}
extension Ticket {
    var directPrompt:String {
        guard let range=prompt.range(of:"请将正文夹在两个标记之间。",options:.backwards) else{return prompt}
        return String(prompt[..<range.lowerBound])+"只输出要求的正文，不要添加编号或外层标记。"
    }
}
