import Foundation
import ApplicationServices
var calls=[Ticket]()
var lost=0,malformed=false,simulateSend=false,attempts=0
var mockPath=FileManager.default.currentDirectoryPath+"/mock-cli"
struct Panel {
    let win="window" as CFString
    var busy=false
    var rows:[String]=[]
    let field=(value:"",label:"")
    var transcript:String {
        guard let ix=calls.lastIndex(where:{$0.player==player}) else{return ""}
        let t=calls[ix]
        if malformed && ix==2 {return "BEGIN"+t.tag+"格式异常END"+t.tag}
        let reply=t.prompt.contains("现在结束") || t.prompt.contains("作为中立评委") ? "正方：26,28,21,13\n反方：28,24,20,14\n双方各有亮点，反驳拉开差距。" : (t.prompt.contains("比赛已结束") ? "感言" : "发言")+String(ix+1)
        return t.prompt+"\nBEGIN"+t.tag+reply+"END"+t.tag
    }
    let player:Player
    init(_ p:Player)throws{
        if lost>0 && !calls.isEmpty {lost-=1;throw Issue("暂时无法读取")}
        player=p
    }
    func check(_ p:Player,_ s:String?)throws{}
}
@MainActor func sendSilent(_ t:Ticket,previous:String?,pinned:CFString?,allowPaste:Bool,pressed:()->Void) async throws -> CFString {
    attempts+=1
    if simulateSend && attempts==1 {throw Issue("未写入")}
    calls.append(t);pressed()
    if simulateSend {throw Issue("发送按钮状态未知")}
    return "window" as CFString
}
@main struct Test {
    @MainActor static func main() async throws {
        let good="正方：26,28,21,13\n反方：28,24,20,14\n双方各有亮点，反驳拉开差距。"
        let v=Verdict(good)!
        precondition(v.left==88 && v.right==86 && v.result=="正方胜")
        precondition(Verdict(good.replacingOccurrences(of:"26,",with:"31,"))==nil)
        precondition(Verdict(good.replacingOccurrences(of:"24,",with:"-1,"))==nil)
        precondition(Verdict(good.replacingOccurrences(of:"28,24",with:"28,26"))!.result.hasPrefix("反方胜"))
        precondition(Verdict(good.replacingOccurrences(of:"28,24,20,14",with:"26,28,21,13"))!.result.hasPrefix("平局"))
        print("score checks, tiebreak and draw OK")
        let suite="debate.test."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        let vault=Vault()
        let owner=Arena(store:Presets(defaults:defaults,vault:vault))
        owner.didRestore=true
        owner.setMode(true)
        owner.game.topic="PRIVATE_TOPIC"
        owner.game.rounds=1
        owner.connections.first=Endpoint(base:"https://example.invalid/v1",model:"m1",key:"FAKE_SECRET",backup:"fallback")
        owner.game.positiveStyle=Style(voice:.wit,rigor:.strict,length:.long)
        owner.game.negativeStyle=Style(voice:.cross,rigor:.casual,length:.short)
        owner.persist()
        let plain=try owner.store.load(Presets.last)
        precondition(plain.connections.first.key.isEmpty && vault.memory.isEmpty)
        owner.remember=true
        owner.persist()
        try owner.savePreset("组合")
        let json=String(decoding:defaults.data(forKey:"debate.presets.v1")!,as:UTF8.self)
        precondition(!json.contains("FAKE_SECRET") && !json.contains("PRIVATE_TOPIC"))
        let relaunch=Arena(store:Presets(defaults:defaults,vault:vault))
        relaunch.restoreOnce()
        precondition(relaunch.snapshot==owner.snapshot && relaunch.game.topic != owner.game.topic)
        relaunch.game.rounds=3
        relaunch.applyPreset("组合")
        precondition(relaunch.snapshot==owner.snapshot && vault.memory.count==2)
        let first=relaunch.game.request().prompt
        precondition(first.contains("脱口秀") && first.contains("220 至 350") && first.contains("界定关键概念"))
        relaunch.game.speeches.append(Speech(title:"第 1 轮",player:.positive,text:"甲"))
        let second=relaunch.game.request().prompt
        precondition(second.contains("交叉质询") && second.contains("日常短句") && second.contains("50 至 90") && second.contains("回应对方"))
        relaunch.game.speeches.append(Speech(title:"第 1 轮",player:.negative,text:"乙"))
        precondition(relaunch.game.request().prompt.contains("不因术语多"))
        relaunch.reset()
        precondition(relaunch.snapshot==owner.snapshot && relaunch.game.speeches.isEmpty)
        relaunch.remember=false
        relaunch.persist()
        precondition(vault.memory.count==1)
        try relaunch.deletePreset("组合")
        precondition(vault.memory.isEmpty && relaunch.presetNames.isEmpty)
        print("presets, simulated vault, reset, styles and judge OK")
        let a=Arena()
        func waitFor(_ check:()->Bool) async throws {
            for _ in 0..<3000 {
                if check(){return}
                try await Task.sleep(nanoseconds:1_000_000)
            }
            fatalError("Timeout: "+a.note)
        }
        a.game.rounds=10;a.begin()
        try await waitFor{a.finished}
        precondition(calls.count==23 && a.game.speeches.count==23)
        precondition(calls[20].prompt.contains("发言20"))
        precondition(calls[21].prompt.contains("正方胜") && calls[22].prompt.contains("正方胜"))
        precondition(!calls[22].prompt.contains("感言21"))
        precondition(a.game.record.contains("感言22") && a.game.record.contains("感言23"))
        print("10 rounds, independent notifications, both replies OK")
        calls=[];a.reset();a.game.pro = .deep;a.game.host = .gpt;a.game.rounds=1
        a.begin();try await waitFor{calls.count==4}
        a.pause();a.begin();try await waitFor{a.finished}
        precondition(calls.map(\.player)==[.deep,.gem,.deep,.gem])
        precondition(a.game.speeches[2].player == .gpt && a.game.record.contains("正方 DeepSeek Harness  88/100"))
        precondition(a.game.reactions.count==2)
        print("GPT stub, reverse positions, pause and resume without duplicate OK")
        calls=[];a.reset();a.automatic=false;a.game.rounds=50;a.begin()
        for i in 1...3 {a.manual="测试发言"+String(i);a.submitManual()}
        a.finish()
        precondition(a.ticket!.prompt.contains("测试发言2") && !a.ticket!.prompt.contains("测试发言3"))
        a.manual="错误";a.submitManual()
        precondition(a.badScore && a.game.verdict==nil && a.game.speeches.count==3)
        a.manual=good;a.submitManual()
        precondition(a.ticket?.player == .deep)
        a.manual="回应一";a.submitManual()
        precondition(a.ticket?.player == .gem && !a.ticket!.prompt.contains("回应一"))
        a.manual="回应二";a.submitManual()
        precondition(a.finished && a.game.speeches.count==6)
        print("early verdict, bad score rejection, manual completion OK")
        a.reset();a.begin()
        for _ in 1...100 {a.manual="手动输入";a.submitManual()}
        a.manual=good;a.submitManual()
        for _ in 1...2 {a.manual="谢谢评委";a.submitManual()}
        precondition(a.finished && a.game.speeches.count==103)
        print("50 rounds OK")
        a.reset();calls=[];mockPath="/does-not-exist";a.automatic=true;a.game.rounds=1;a.begin()
        try await waitFor{!a.running}
        precondition(a.game.speeches.count==2 && !a.finished && !a.expanded)
        a.changeHost(.gem);a.begin()
        try await waitFor{a.finished}
        precondition(calls.count==5 && a.game.speeches[2].player == .gem)
        print("judge replacement OK")
        let t=Ticket(player:.deep,tag:"24242424",prompt:"")
        let msg="辩论场 24242424\n【材料结束】"
        precondition(t.completedText([msg,"已完成","已完成，用时 ","1","秒","这是有效发言内容","复制"])=="这是有效发言内容")
        precondition(t.completedText([msg,"尚未完成","这是有效发言内容","复制"])==nil)
        precondition(t.completedText([msg,msg,"已完成","这是有效发言内容","复制"])==nil)
        let g=Ticket(player:.gem,tag:t.tag,prompt:"")
        precondition(g.completedText([msg,"这是一条测试发言","答得好"])=="这是一条测试发言")
        print("bounded unmarked reply and rejection OK")
        a.reset();calls=[];malformed=true;simulateSend=true;attempts=0;lost=3;a.begin()
        try await waitFor{a.finished}
        precondition(calls.count==6 && attempts==7 && lost==0 && a.game.reactions.count==2)
        print("transient errors, uncertain send, automatic regrading OK")
        a.reset();calls=[];malformed=false;simulateSend=false
        a.setMode(true)
        a.game.rounds=1
        a.begin()
        precondition(!a.running && a.ticket==nil && calls.isEmpty)
        var e=Endpoint(base:"https://example.invalid/v1/",model:"model-A",key:"dummy-token")
        let req=try e.request("hello")
        precondition(req.url?.absoluteString=="https://example.invalid/v1/chat/completions")
        precondition(req.value(forHTTPHeaderField:"Authorization")=="Bearer dummy-token")
        for base in ["http://example.invalid/v1","https://me@example.invalid","https://example.invalid/#private","https://example.invalid?key=x"]{
            var bad=e;bad.base=base
            precondition((try? bad.request("hello")) == nil)
        }
        e.base="http://127.0.0.1:11434/v1/chat/completions"
        let local=try e.request("hello")
        precondition(local.url?.absoluteString==e.base)
        let invalid=Data("{}".utf8)
        for status in [200,301,401,429,500] {precondition((try? Endpoint.parse(invalid,status:status))==nil)}
        a.connections.first=e
        a.begin();try await waitFor{a.finished || !a.running}
        precondition(a.finished && a.game.speeches.count==5 && a.game.verdict?.left==88 && calls.isEmpty)
        precondition(!a.game.record.contains("dummy-token") && !a.game.record.contains("127.0.0.1"))
        precondition(seenModels == Array(repeating:"model-A",count:5))
        a.reset();seenModels=[]
        e.model="model-B";a.connections.second=e
        e.model="model-C";a.connections.judge=e
        a.begin();try await waitFor{a.finished || !a.running}
        precondition(a.finished && seenModels==["model-A","model-B","model-C","model-A","model-B"])
        precondition(a.game.record.contains("model-C") && a.game.reactions.count==2 && calls.isEmpty)
        print("Shared and independent providers, HTTP validation and export privacy OK")
        precondition(Endpoint.retryAfter("8")==8 && Endpoint.retryAfter("n/a")==0)
        precondition(Endpoint.retryAfter("Thu, 01 Jan 1970 00:00:59 GMT",now:Date(timeIntervalSince1970:0))==59)
        a.reset();seenModels=[];simStatuses=[503,503,200];a.begin()
        try await waitFor{a.finished || !a.running}
        precondition(a.finished && a.game.speeches.count==5 && seenModels.count==7)
        a.reset();seenModels=[];simStatuses=[200,503,503,503,503];a.begin()
        try await waitFor{!a.running}
        precondition(a.game.speeches.count==1 && seenModels.count==5 && a.ticket?.player == .negative)
        a.begin();try await waitFor{a.finished || !a.running}
        precondition(a.finished && seenModels.count==9 && a.game.speeches.count==5)
        a.reset();seenModels=[];simStatuses=[503,503,503,503];a.connections.first.backup="model-reserve"
        a.begin();try await waitFor{!a.running}
        precondition(a.finished && seenModels[4]=="model-reserve" && seenModels[7]=="model-A")
        precondition(a.game.speeches.first?.displayName=="model-reserve（备用）")
        a.reset();seenModels=[];simStatuses=[401];a.begin();try await waitFor{!a.running}
        precondition(seenModels.count==1 && a.game.speeches.isEmpty)
        a.reset();seenModels=[];simStatuses=[503];a.begin()
        try await waitFor{a.note.contains("503")}
        a.pause();try await Task.sleep(nanoseconds:90_000_000)
        precondition(seenModels.count==1 && !a.running && a.game.speeches.isEmpty)
        print("503 retries, Retry-After, resume, backup, 401, cancellation OK")


    }
}
struct Issue: LocalizedError {
    var message:String
    init(_ message:String){ self.message=message }
    var errorDescription:String? { message }
}
var seenModels=[String]()
var simStatuses=[Int]()
final class TestTransport:URLProtocol,@unchecked Sendable {
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        var data=request.httpBody ?? Data()
        if let stream=request.httpBodyStream {
            stream.open();defer{stream.close()}
            var bytes=[UInt8](repeating:0,count:4096)
            while stream.hasBytesAvailable {
                let count=stream.read(&bytes,maxLength:bytes.count)
                if count<=0 {break}
                data.append(contentsOf:bytes.prefix(count))
            }
        }
        let obj=try! JSONSerialization.jsonObject(with:data) as! [String:Any]
        let prompt=(obj["messages"] as! [[String:String]])[0]["content"]!
        precondition(!prompt.contains("dummy-token") && !prompt.contains("请将正文夹在两个标记之间"))
        seenModels.append(obj["model"] as! String)
        let answer=prompt.contains("作为中立评委") ? "正方：26,28,21,13\n反方：28,24,20,14\n双方各有亮点，反驳拉开差距。" : (prompt.contains("比赛已结束") ? "感谢对手" : "模拟发言")
        if prompt.contains("比赛已结束"){precondition(!prompt.contains("感谢对手"))}
        let reply=try! JSONSerialization.data(withJSONObject:["choices":[["message":["content":answer],"finish_reason":"stop"]]])
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:simStatuses.isEmpty ? 200 : simStatuses.removeFirst(),httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:reply)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
