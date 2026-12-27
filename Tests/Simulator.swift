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
    }
}
struct Issue: LocalizedError {
    var message:String
    init(_ message:String){ self.message=message }
    var errorDescription:String? { message }
}
