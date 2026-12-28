import SwiftUI
import ApplicationServices
import UniformTypeIdentifiers

@MainActor final class Arena: ObservableObject {
    @Published var game=Match()
    @Published var automatic=true
    @Published var allowPaste=true
    @Published var assist=false
    var scoreRetries=0
    var replyLabel:String?
    @Published var note="先在两个应用各开一个空白对话，选择模型并保留窗口。"
    @Published var ticket:Ticket?
    @Published var running=false
    @Published var finished=false
    @Published var manual=""
    @Published var expanded=false
    @Published var sent=false
    @Published var saveNote=""
    @Published var badScore=false
    var deferred:Ticket?
    var job:Task<Void,Never>?
    var previous=[Player:String]()
    var pinned=[Player:AXUIElement]()
    @Published var connections=Connections()
    @Published var remember=false
    @Published var presetNames:[String]=[]
    @Published var activePreset=""
    @Published var storageWarning=""
    let store:Presets
    init(store:Presets?=nil){self.store=store ?? Presets()}
    var didRestore=false
    var blockAutosave=false
    var snapshot:Setup{
        Setup(connections:connections,pro:game.pro,host:game.host,rounds:game.rounds,
              positive:game.positiveStyle,negative:game.negativeStyle,automatic:automatic,
              paste:allowPaste,assist:assist,remember:remember)
    }
    func restoreOnce() {
        guard !didRestore else{return}
        didRestore=true;presetNames=store.names
        if store.all.contains(where:{$0.name==Presets.last}) {
            applyPreset(Presets.last)
        } else if Player.debaters.contains(where:{NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0.bundle)==nil}){
            setMode(true)
        }
    }
    func persist(){
        guard didRestore,!blockAutosave else{return}
        do {try store.save(Presets.last,setup:snapshot);storageWarning=""}
        catch {storageWarning="本次设置未保存。"+error.localizedDescription}
    }
    func savePreset(_ name:String)throws{
        guard !name.isEmpty,name.count<=40,name != Presets.last else{throw Issue("预设名需为 1 至 40 个字，不能使用“上次配置”。")}
        try store.save(name,setup:snapshot)
        presetNames=store.names;activePreset=name
        note="已保存「"+name+"」。从预设菜单可直接套用。"
    }
    func applyPreset(_ name:String){
        guard ticket==nil,!finished else{return}
        do {
            let s=try store.load(name)
            blockAutosave=false
            game.pro=s.pro;game.host=s.host;game.rounds=s.rounds
            game.positiveStyle=s.positive;game.negativeStyle=s.negative
            automatic=s.automatic;allowPaste=s.paste;assist=s.assist
            connections=s.connections;remember=s.remember
            updateNames();activePreset=name==Presets.last ? "" : name
            note=name==Presets.last ? "已恢复上次配置。" : "已套用「"+name+"」。"
            if game.universal && !remember && automatic && s.endpoints.contains(where:{$0.service == .api}) {note+=" 如接口要求密钥，请在配置模型中填写。"}
            storageWarning=""
            if name != Presets.last {persist()}
        }catch{
            if name==Presets.last {blockAutosave=true;setMode(true)}
            storageWarning=error.localizedDescription
        }
    }
    func deletePreset(_ name:String)throws{
        try store.delete(name);presetNames=store.names
        if activePreset==name {activePreset=""}
        note="已删除预设。当前配置仍保留。"
    }
    func updateNames(){
        game.labels.removeAll()
        if game.universal {
            for p in Player.roles {
                game.labels[p]=automatic ? connections.resolved(p).label : "手动"
            }
        }
    }
    func setMode(_ custom:Bool){
        guard ticket==nil,!finished else{return}
        game.pro=custom ? .positive : .gem
        game.host=custom ? .referee : .gem
        updateNames()
        note=custom ? "点击配置模型，或关闭自动接力后手动使用任意聊天工具。" : "请在 Gemini 和 DeepSeek Harness 各开一个空白对话。"
    }
    func inspect() {
        if game.universal {
            guard automatic else {note="手动模式无需配置接口。";return}
            do{try connections.validate();note="配置格式有效，未发送网络请求。"}
            catch{note=error.localizedDescription}
            return
        }
        if !AXIsProcessTrusted(){note="后台接力需要辅助功能权限。可在系统设置 → 隐私与安全性 → 辅助功能中添加「辩论场」，或关闭后台接力。";return}
        note=Player.debaters.map{p in
            do {let a=try Panel(p);try a.check(p,nil);return p.rawValue+" 已识别空白对话"}
            catch{return error.localizedDescription}
        }.joined(separator:"  ·  ")
    }
    func begin() {
        guard !running,!finished,!badScore else{return}
        if game.universal && ticket==nil && game.speeches.isEmpty {
            updateNames()
            if automatic {
                do{try connections.validate()}catch{note=error.localizedDescription;return}
            }
        }
        saveNote=""
        replyLabel=nil
        if ticket==nil {ticket=game.request();sent=false;manual=""}
        guard let t=ticket else{return}
        expanded = !automatic
        if !automatic {note=sent ? "已提交过请求，请核对 "+t.player.rawValue+" 的回复，勿重复发送。" : "请把提示发给 "+t.player.rawValue+"，再粘贴回复。";return}
        running=true
        job=Task {
            do {
                try Task.checkCancellation()
                if game.universal {
                    let endpoint=connections.resolved(t.player)
                    note="正在请求 "+t.player.rawValue+" · "+endpoint.label+"…"
                    let text:String
                    if endpoint.service == .codex {text=try await Summary.run(t)}
                    else {
                        let (answer,actual)=try await endpoint.run(t){self.note=$0}
                        try Task.checkCancellation()
                        guard ticket?.tag==t.tag else{return}
                        text=answer
                        if game.verdict==nil && actual != endpoint.label {
                            game.labels[t.player]=actual+"（备用）"
                        } else if game.verdict==nil {game.labels[t.player]=actual}
                        if game.verdict != nil { replyLabel=actual == endpoint.label ? actual : actual+"（备用）" }
                    }
                    try Task.checkCancellation()
                    guard ticket?.tag==t.tag else{return}
                    accept(t.answer(text) ?? text);return
                }
                if t.player == .gpt {
                    note="GPT 正在通过 ChatGPT 自带的 Codex 评审已完成的轮次…"
                    let result=try await Summary.run(t)
                    try Task.checkCancellation()
                    guard ticket?.tag==t.tag else{return}
                    accept(result);return
                }
                if !sent {
                    try Task.checkCancellation()
                    note="正在检查 "+t.player.rawValue+" 的对话与草稿…"
                    if game.speeches.isEmpty && previous.isEmpty && pinned.count<2 {
                        for p in Player.debaters {
                            for attempt in 0...3 {
                                do {
                                    let a=try Panel(p);try a.check(p,nil);pinned[p]=a.win;break
                                }catch{
                                    if attempt==3 {throw error}
                                    try await Task.sleep(nanoseconds:500_000_000)
                                }
                            }
                        }
                    }
                    if pinned[t.player]==nil {
                        let a=try Panel(t.player);try a.check(t.player,previous[t.player]);pinned[t.player]=a.win
                    }
                    let bound=try await deliver(t,previous:previous[t.player],pinned:pinned[t.player],allowPaste:allowPaste,assist:assist){self.sent=true}
                    try Task.checkCancellation()
                    pinned[t.player]=bound
                }
                // Submit both independent notices before collecting the two replies.
                if game.verdict != nil && game.reactions.isEmpty && deferred==nil && t.player==game.pro {
                    deferred=t;ticket=game.request(for:game.pro.opponent);sent=false
                    running=false;manual="";begin();return
                }
                note="等待 "+t.player.rawValue+" 的完整回复…"
                var last="",same=0,unavailable=0
                for _ in 0..<240 {
                    try await Task.sleep(nanoseconds:1_200_000_000)
                    let view:Panel
                    do{view=try Panel(t.player);unavailable=0}
                    catch{
                        unavailable+=1;last="";same=0
                        if unavailable>=10 {throw error}
                        continue
                    }
                    if let w=pinned[t.player],!CFEqual(w,view.win){throw Issue("窗口已更换，已暂停读取。")}
                    guard !view.busy,view.field.value.isEmpty else {last="";same=0;continue}
                    let marked=t.answer(view.transcript)
                    guard let body=marked ?? t.completedText(view.rows) else {last="";same=0;continue}
                    same = body==last ? same+1 : 1
                    if same >= (marked==nil ? 3 : 2) {
                        try Task.checkCancellation()
                        accept(body);return
                    }
                    last=body
                }
                throw Issue("未确认完整回复。保留当前进度，点继续读取，不会重新发送。")
            } catch {
                guard !Task.isCancelled else{return}
                running=false;expanded=false;note=error.localizedDescription
            }
        }
    }
    func changeHost(_ host:Player){
        guard game.judging,!running,!finished else{return}
        scoreRetries=0;badScore=false;game.host=host;ticket=game.request();sent=false;manual="";expanded = !automatic
        note="已切换评委。点击继续提交完整记录。"
    }
    func pause() {
        job?.cancel();running=false;note="已暂停接力。已提交的请求可能仍在桌面应用中生成。"
    }
    func accept(_ text:String) {
        guard let t=ticket else{return}
        previous[t.player]=t.tag
        var heading=game.title, body=text
        if game.judging {
            guard let score=Verdict(text) else {
                if automatic && scoreRetries<1 {
                    scoreRetries+=1;running=false;ticket=nil;sent=false;begin();return
                }
                running=false;expanded = !automatic;manual=text;badScore=true
                note="评分格式有误，未通知辩手。前两行分别写正方：逻辑,反驳,论据,表达 和反方对应分数（上限 30,30,25,15），第三行写点评。"
                return
            }
            game.verdict=score
            body=game.announcement
            if game.early {body="提前评审，仅计前 \(game.speeches.count/2) 个完整轮次。\n"+body}
        } else if game.verdict != nil {
            guard !game.reactions.contains(t.player) else {return}
            game.reactions.append(t.player)
            heading=(t.player==game.pro ? "正方" : "反方")+" · 赛后回应"
        }
        game.speeches.append(Speech(title:heading,player:t.player,text:body,displayName:replyLabel ?? game.labels[t.player]))
        running=false;ticket=nil;sent=false;manual="";expanded=false;badScore=false
        if game.reactions.count==2 {
            finished=true;note="两位辩手都已回应，完整记录可导出。";return
        }
        if game.verdict != nil {
            let next=deferred ?? game.request(for:game.reactions.contains(game.pro) ? game.pro.opponent : game.pro)
            sent = deferred != nil
            deferred=nil;ticket=next
        }
        begin()
    }
    func fetchPreview(){
        guard let t=ticket,t.player == .deep,!running else{return}
        do {
            let v=try Panel(.deep)
            guard !v.busy,v.field.value.isEmpty else {throw Issue("请等 DeepSeek 完成回复，并确认输入框为空。")}
            if let w=pinned[.deep],!CFEqual(w,v.win){throw Issue("窗口已经更换，请手动核对。")}
            guard let candidate=t.answer(v.transcript) ?? deepPreview(v.rows,tag:t.tag) else {throw Issue("无法唯一确认本轮回复，请先检查 DeepSeek 会话。")}
            manual=candidate;note="已读入候选发言，核对后点「采用回复」。"
        }catch{note=error.localizedDescription}
    }
    func submitManual(){
        guard let t=ticket,!running else{return}
        let raw=manual.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !raw.isEmpty,raw.count<=2000,!raw.contains("【材料开始】") else {note="请只粘贴回复正文，限 2000 字。";return}
        if let body=t.answer(raw){accept(body)}
        else if raw.contains("BEGIN") || raw.contains("END"){note="编号不匹配，请核对本次回复或仅粘贴正文。"}
        else {accept(raw)}
    }
    func finish(){
        guard game.debating,game.speeches.count>=2 else{return}
        pause();ticket=nil;game.early=true;begin()
    }
    func reset(){
        job?.cancel();ticket=nil;manual="";running=false;finished=false;sent=false
        scoreRetries=0;badScore=false;deferred=nil;game.verdict=nil;game.reactions=[];game.styleSeed=(game.styleSeed+Int.random(in:1...5))%240;game.speeches=[];game.early=false;previous=[:];pinned=[:];expanded=false
        note=game.universal ? "可以继续使用本次配置。" : "下一场请在两个应用重新新建空白对话。";saveNote=""
    }
    func copy(){
        guard let t=ticket else{return}
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.prompt,forType:.string)
        note="已复制提示。先检查是否已有同一草稿或回复，请勿重复发送。"
    }
    func save(){
        let panel=NSSavePanel();panel.nameFieldStringValue="辩论记录.txt";panel.allowedContentTypes=[.plainText]
        let record=game.record
        if panel.runModal() == .OK,let url=panel.url{
            do{try record.write(to:url,atomically:true,encoding:.utf8);saveNote="已保存 "+url.lastPathComponent}
            catch{saveNote=error.localizedDescription}
        }
    }
}
struct EndpointEditor:View {
    let role:String
    let canShare:Bool
    @Binding var endpoint:Endpoint
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            Picker(role,selection:$endpoint.service) {
                ForEach(Service.allCases.filter{canShare || $0 != .shared},id:\.self){Text($0.rawValue)}
            }.pickerStyle(.segmented)
            if endpoint.service == .api {
                TextField("接口基址（包含版本路径）",text:Binding(get:{endpoint.base},set:{ new in
                    if new != endpoint.base {endpoint.key="";endpoint.backup=""}
                    endpoint.base=new
                }))
                HStack{
                    TextField("模型 ID",text:$endpoint.model)
                    SecureField("API Key（按服务要求填写）",text:$endpoint.key)
                }
                TextField("备用模型 ID（可选，同一接口连续 503 后尝试一次）",text:$endpoint.backup)
                if !endpoint.backup.isEmpty {
                    Text("备用模型可能按不同价格计费。下次发言优先使用主模型。").font(.caption)
                }
            }
        }.textFieldStyle(.roundedBorder)
    }
}
struct ProviderSheet:View {
    @ObservedObject var a:Arena
    @Environment(\.dismiss) var dismiss
    @State var draft:Connections
    @State var keepKeys:Bool
    @State var error=""
    var body:some View {
        VStack(alignment:.leading,spacing:13){
            Text("配置辩手与评委").font(.title.bold())
            Text("503 时自动重试 3 次。备用模型沿用同一接口与密钥，留空则不切换。")
            ScrollView { VStack(alignment:.leading,spacing:10) {
            EndpointEditor(role:"正方",canShare:false,endpoint:$draft.first)
            Divider()
            EndpointEditor(role:"反方",canShare:true,endpoint:$draft.second)
            Divider()
            EndpointEditor(role:"评委",canShare:true,endpoint:$draft.judge)
            Text("接口须兼容 OpenAI Chat Completions。填写服务商给出的基址，例如 https://api.example.com/v1，程序自动补齐 /chat/completions。仅向信任的服务提交内容。改地址会清除该项密钥。").font(.callout)
            Text("API 和 Codex 可能消耗额度。取消记住后，上次配置的密钥会被移除，已保存的命名预设有独立副本。").font(.callout).foregroundStyle(.secondary)
            }}.frame(height:370)
            Toggle("用本机钥匙串记住 API Key",isOn:$keepKeys)
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
            HStack{
                Button("清空表单"){draft=Connections();keepKeys=false;error=""}
                Spacer()
                Button("取消"){dismiss()}
                Button("保存并应用"){
                    if a.automatic {
                        do{try draft.validate()}catch{self.error=error.localizedDescription;return}
                    }
                    a.remember=keepKeys;a.connections=draft;a.blockAutosave=false;a.persist();if a.game.verdict==nil {a.updateNames()}
                    a.note="已应用角色配置。开始后会向所选服务发送辩题与比赛内容。"
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width:620)
    }
}

struct StyleRow:View {
    let title:String
    let color:Color
    @Binding var style:Style
    var body:some View{
        HStack(spacing:12){
            Text(title).bold().foregroundStyle(color)
            Picker("风格",selection:$style.voice){
                ForEach(Voice.allCases,id:\.self){Text($0.rawValue)}
            }
            Picker("严谨度",selection:$style.rigor){
                ForEach(Rigor.allCases,id:\.self){Text($0.rawValue)}
            }
            Picker("篇幅",selection:$style.length){
                ForEach(Length.allCases,id:\.self){Text($0.rawValue+" · "+$0.range+" 字")}
            }
        }
    }
}
struct PresetSheet:View {
    @ObservedObject var a:Arena
    @Environment(\.dismiss) var dismiss
    @State var name=""
    @State var error=""
    @State var confirm=""
    @State var showConfirm=false
    @State var removing=false
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Text("管理预设").font(.title2.bold())
            Text("保存当前模型、评委、风格、严谨度、篇幅、轮数及接力设置。不会保存辩题或发言。").fixedSize(horizontal:false,vertical:true)
            if a.game.universal {Text(a.remember ? "API Key 将单独保存在本机钥匙串。" : "未开启钥匙串。预设不含 API Key，套用后可能需要重新填写。").foregroundStyle(.secondary)}
            HStack{
                TextField("预设名称，例如「周末趣辩」",text:$name).textFieldStyle(.roundedBorder)
                Button("保存当前配置"){
                    let label=name.trimmingCharacters(in:.whitespacesAndNewlines)
                    if a.presetNames.contains(label) {confirm=label;removing=false;showConfirm=true}
                    else {save(label)}
                }.buttonStyle(.borderedProminent)
            }
            Divider()
            ScrollView{
                VStack(alignment:.leading){
                    ForEach(a.presetNames,id:\.self){n in
                        HStack{
                            Text(n).lineLimit(1)
                            Spacer()
                            Button("套用"){a.applyPreset(n);dismiss()}
                            Button("更新"){confirm=n;removing=false;showConfirm=true}
                            Button("删除",role:.destructive){confirm=n;removing=true;showConfirm=true}
                        }.padding(.vertical,3)
                    }
                }
            }.frame(height:145)
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
            HStack{Spacer();Button("关闭"){dismiss()}}
        }.padding(22).frame(width:550)
        .alert(removing ? "删除这个预设及其独立密钥？" : "用当前配置覆盖同名预设？",isPresented:$showConfirm){
            Button("取消",role:.cancel){}
            Button(removing ? "删除" : "更新",role:.destructive){
                if removing {do{try a.deletePreset(confirm)}catch{self.error=error.localizedDescription}}
                else {save(confirm)}
            }
        }message:{Text(confirm)}
    }
    func save(_ n:String){
        do {try a.savePreset(n);dismiss()}catch{self.error=error.localizedDescription}
    }
}
struct Room:View{
    @State var presets=false
    @State var settings=false
    @StateObject var a=Arena()
    @State var confirm=false
    let green=Color(red:0.12,green:0.46,blue:0.39)
    let warm=Color(red:0.76,green:0.30,blue:0.14)
    var setup:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{
                TextField("输入辩题",text:$a.game.topic).font(.title2.bold()).textFieldStyle(.plain)
                Button("换题"){a.game.topic=["人生应该有明确的目标吗？","猫比狗更适合做室友吗？","人类应该主动联系外星文明吗？","游戏无限读档会更好玩吗？"].filter{$0 != a.game.topic}.randomElement()!}
            }
            HStack{
                if a.game.universal {
                    ForEach(Player.roles,id:\.self){p in
                        Text(p.rawValue+" · "+a.game.name(p)).lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }else{
                Picker("正方",selection:$a.game.pro){ForEach(Player.debaters,id:\.self){Text($0.rawValue)}}.frame(width:194)
                Text("反方  "+a.game.pro.opponent.rawValue).foregroundStyle(warm)
                Spacer()
                Picker("评委",selection:$a.game.host){ForEach(Player.desktop,id:\.self){Text($0.rawValue)}}.frame(width:194)
                }
                Stepper("\(a.game.rounds) 轮",value:$a.game.rounds,in:1...50).fixedSize()
            }
            StyleRow(title:"正方",color:green,style:$a.game.positiveStyle)
            StyleRow(title:"反方",color:warm,style:$a.game.negativeStyle)
        }.disabled(a.ticket != nil || a.finished)
    }
    var controls:some View{
        HStack{
            if a.ticket == nil && !a.finished {
                Button("检查连接"){a.inspect()}
                Button("开始辩论"){a.begin()}.buttonStyle(.borderedProminent).disabled(a.game.topic.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || a.game.topic.count>160)
            }else if a.running {
                Button("暂停接力"){a.pause()}
            }else if !a.finished {
                if a.automatic && !a.badScore && !a.sent && a.ticket?.player == .deep && !a.allowPaste {
                    Button("开启自动粘贴并重试"){a.allowPaste=true;a.begin()}
                }
                if a.badScore {Button("重新请评委打分"){a.changeHost(a.game.host);a.begin()}}
                else if a.automatic {Button(a.sent ? "继续读取" : "继续"){a.begin()}.buttonStyle(.borderedProminent)}
                Button(a.expanded ? "收起备用操作" : "备用操作"){a.expanded.toggle()}
            }
            if a.game.speeches.count >= 2 && a.game.debating && !a.finished {Button("提前评审"){a.finish()}}
            Spacer()
            if !a.game.speeches.isEmpty {Button("导出记录"){a.save()}}
            if a.ticket != nil || a.finished {Button("新一场"){confirm=true}}
        }
    }
    var relay:some View{
        VStack(alignment:.leading){
            HStack{
                Text("手动接力 · "+(a.ticket?.player.rawValue ?? "")).bold()
                Button("复制本轮提示"){a.copy()}
                if !a.game.universal && a.automatic && !a.badScore && !a.sent && a.ticket?.player != .gpt { Button("已手动发送，读取回复"){a.sent=true;a.begin()} }
                Spacer()
                if a.ticket?.player == .deep {Button("读入回复"){a.fetchPreview()}.disabled(!a.manual.isEmpty)}
                Button("采用回复"){a.submitManual()}.disabled(a.manual.isEmpty)
            }
            Text(a.game.universal ? "请粘贴本轮角色的完整回答。" : "DeepSeek 可点「读入回复」预览。也可手动粘贴本次回答。").font(.callout)
            TextEditor(text:$a.manual).frame(height:65).border(Color.secondary.opacity(0.35))
        }.padding(12).background(.orange.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
    }
    var feed:some View{
        ScrollViewReader{proxy in
            ScrollView{
                VStack(alignment:.leading,spacing:14){
                    if a.game.speeches.isEmpty {
                        VStack(spacing:12){
                            Text("VS").font(.system(size:42,weight:.heavy,design:.serif)).foregroundStyle(.secondary)
                            Text("开始后自动交替发言、评分、通知赛果并收回两份感言。")
                            if a.game.universal { Text("无需 Gemini 或 DeepSeek 客户端。共用模型时，三个角色均由同一模型模拟。").foregroundStyle(.secondary) } else {
                            Text("若允许短暂切窗，程序会在后台投递失败后尝试切换到辩手窗口，再返回原应用。").font(.callout).foregroundStyle(.secondary)
                            if a.game.host != .gpt { Text("当前评委也参与辩论。选 GPT 可由第三方评审。").font(.callout).foregroundStyle(.secondary) }
                            }
                            Text("请使用纯聊天模式，关闭不需要的工具。辩题与发言会提交给所选服务，消耗账号额度。").font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).padding(.top,26)
                    }
                    ForEach(a.game.speeches){s in
                        let ink=s.title=="评委总结与评分" ? Color.indigo : s.player==a.game.pro ? green : warm
                        VStack(alignment:.leading,spacing:9){
                            Text(s.title+"   /   "+(s.displayName ?? s.player.rawValue)).font(.headline).foregroundStyle(ink)
                            Text(s.text).font(.body).lineSpacing(5).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(ink.opacity(0.08),in:RoundedRectangle(cornerRadius:12)).id(s.id)
                    }
                }
            }.onChange(of:a.game.speeches.count){_,_ in if let id=a.game.speeches.last?.id{proxy.scrollTo(id,anchor:.bottom)}}
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("辩论场").font(.largeTitle.bold())
                Text("2.5").foregroundStyle(.secondary)
                Menu("预设"){
                    ForEach(a.presetNames,id:\.self){name in Button(name){a.applyPreset(name)}}
                    Divider()
                    Button("另存或管理预设…"){presets=true}
                }.fixedSize().disabled(a.ticket != nil || a.finished)
                Spacer()
                Picker("接入方式",selection:Binding(get:{a.game.universal},set:{a.setMode($0)})){
                    Text("桌面应用").tag(false)
                    Text("通用模式").tag(true)
                }.pickerStyle(.segmented).frame(width:270).disabled(a.ticket != nil || a.finished)
                if a.game.universal {
                    Button("配置模型"){settings=true}.disabled(a.running || a.finished)
                }
                Toggle("自动接力",isOn:$a.automatic).toggleStyle(.switch).disabled(a.running || a.finished).onChange(of:a.automatic){_,v in if !v {a.expanded=true};if a.ticket==nil && !a.finished {a.updateNames()}}
            }
            Divider()
            setup
            HStack {
                if a.game.universal {
                    Text(a.automatic ? "按角色独立请求 · 不使用辅助功能和自动粘贴" : "手动模式 · 可使用任意聊天工具").font(.callout)
                }else{
                Toggle("DeepSeek 自动粘贴",isOn:$a.allowPaste).disabled(a.running || a.finished)
                Toggle("后台失败时允许短暂切窗",isOn:$a.assist).disabled(a.running || a.finished || !a.automatic)
                Spacer()
                }
                if !a.game.universal && a.game.judging && !a.running && !a.finished {
                    Menu("改用其他评委"){
                        ForEach(Player.desktop.filter{$0 != a.game.host},id:\.self){p in Button(p.rawValue){a.changeHost(p)}}
                    }.fixedSize()
                }
            }
            if a.game.host == .gpt && a.game.verdict == nil {
                Text("GPT 评审将通过 ChatGPT 自带的 Codex 提交完整轮次的记录，使用 Codex 额度。").font(.callout).foregroundStyle(.secondary)
            }
            if let v=a.game.verdict {
                HStack {
                    Text("正方   "+String(v.left)+" / 100").foregroundStyle(green)
                    Spacer()
                    Text(v.result).foregroundStyle(Color.indigo)
                    Spacer()
                    Text("反方   "+String(v.right)+" / 100").foregroundStyle(warm)
                }.font(.title3.bold()).monospacedDigit().padding(12).background(Color.indigo.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
            } else {
                ProgressView(value:Double(a.game.speeches.count),total:Double(a.game.rounds*2))
                Text("逻辑 30  ·  反驳 30  ·  论据 25  ·  表达 15     同分依次比较各项，全部相同则平局。提前评审只计完整轮次。").font(.caption).foregroundStyle(.secondary)
            }
            if let t=a.ticket {Text((a.game.verdict == nil ? a.game.title : (a.sent ? "读取赛后回应" : "通知赛果"))+"   ·   "+t.player.rawValue+"   ·   "+t.tag).font(.headline)}
            if !a.storageWarning.isEmpty {Text(a.storageWarning).foregroundStyle(.red)}
            Text(a.note).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            controls
            if a.expanded && !a.running && a.ticket != nil {relay}
            feed
            Text(a.saveNote.isEmpty ? (a.game.universal ? "暂停后继续可能再次计费。退出前请导出记录。" : "DeepSeek 自动粘贴会临时使用剪贴板并尝试恢复。暂停可阻止后续接力，关闭前请导出记录。") : a.saveNote).font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(minWidth:860,minHeight:700).tint(green)
        .sheet(isPresented:$settings){ProviderSheet(a:a,draft:a.connections,keepKeys:a.remember)}
        .sheet(isPresented:$presets){PresetSheet(a:a)}
        .onChange(of:a.snapshot){_,_ in a.persist()}
        .onAppear {a.restoreOnce()}
        .onDisappear{a.pause()}
        .alert("清空本场记录？",isPresented:$confirm){Button("取消",role:.cancel){};Button("新一场",role:.destructive){a.reset()}}message:{Text("未导出的内容将丢失。此操作不会删除两个应用中的聊天。")}
    }
}
@main struct Debate:App{
    var body:some Scene{Window("辩论场 2.5",id:"arena"){Room()}.defaultSize(width:910,height:760)}
}
