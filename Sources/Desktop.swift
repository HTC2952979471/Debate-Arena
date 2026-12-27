import AppKit
import ApplicationServices

struct Issue: LocalizedError {
    var message:String
    init(_ message:String){ self.message=message }
    var errorDescription:String? { message }
}
func attribute(_ el:AXUIElement,_ name:String) -> CFTypeRef? {
    var v:CFTypeRef?
    guard AXUIElementCopyAttributeValue(el,name as CFString,&v) == .success else {return nil}
    return v
}
struct Item {
    let el:AXUIElement
    let role:String, label:String, value:String, ident:String
    let enabled:Bool
    init(_ el:AXUIElement) {
        self.el=el
        var buffer:CFArray?
        let keys=["AXRole","AXDescription","AXTitle","AXValue","AXIdentifier","AXEnabled","AXPlaceholderValue","AXHelp"]
        AXUIElementCopyMultipleAttributeValues(el, keys as CFArray, [], &buffer)
        let ar = buffer as? [Any] ?? []
        func s(_ i:Int)->String { ar.indices.contains(i) ? ar[i] as? String ?? "" : "" }
        role=s(0);label=[s(1),s(2),s(6),s(7)].filter{!$0.isEmpty}.joined(separator:" ");value=s(3);ident=s(4)
        enabled=ar.count>5 && (ar[5] as? Bool == true)
    }
}
struct Panel {
    let win:AXUIElement
    let field:Item
    let send:Item?
    let transcript:String
    let rows:[String]
    let busy:Bool
    let hasReply:Bool
    let title:String
    init(_ p:Player) throws {
        guard AXIsProcessTrusted() else {throw Issue("请在系统设置 → 隐私与安全性 → 辅助功能中允许「辩论场」，或改用手动接力。")}
        let apps=NSRunningApplication.runningApplications(withBundleIdentifier:p.bundle).filter{ !$0.isTerminated && $0.activationPolicy != .prohibited }
        guard apps.count==1, let app=apps.first else {throw Issue("请只打开一个 \(p.rawValue) 应用。")}
        let ax=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax,1.2)
        if p == .deep && attribute(ax,"AXManualAccessibility") as? Bool != true {
            _=AXUIElementSetAttributeValue(ax,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        }
        let wins=(attribute(ax,"AXWindows") as? [AXUIElement] ?? []).filter{ (attribute($0,"AXSubrole") as? String) == "AXStandardWindow" }
        guard wins.count==1, let w=wins.first, attribute(w,"AXMinimized") as? Bool != true else {throw Issue("请为 \(p.rawValue) 保留一个未最小化的主窗口，可被其他窗口遮挡。")}
        win=w;title=attribute(w,"AXTitle") as? String ?? ""
        var entries=[Item]()
        func walk(_ e:AXUIElement,_ depth:Int) {
            guard depth<40,entries.count<2500 else{return}
            let it=Item(e);entries.append(it)
            if ["AXOutline","AXMenu","AXToolbar","AXButton","AXTextField","AXStaticText"].contains(it.role) {return}
            if it.role=="AXList" && it.label.contains("边栏"){return}
            for child in attribute(e,"AXChildren") as? [AXUIElement] ?? [] {walk(child,depth+1)}
        }
        walk(w,0)
        let fields=entries.filter{$0.role=="AXTextArea" && (p == .gem ? $0.label.contains("问问 Gemini") || $0.label.contains("Ask Gemini") : ["发消息","描述你想要","调用指令","Send a message","Describe what"].contains(where:$0.label.contains))}
        guard fields.count==1,let f=fields.first else {throw Issue("没有唯一识别到 \(p.rawValue) 聊天框。请确认已打开对话，并保持未最小化。")}
        field=f
        let buttons=entries.filter{$0.role=="AXButton"}
        hasReply=buttons.contains{$0.ident=="copy-button" || $0.label.contains("好的回答") || $0.label.contains("复制回答")}
        busy=buttons.contains{$0.ident=="stop_button" || $0.label.contains("停止生成") || $0.label.contains("Stop generating")}
        let matches=buttons.filter{ $0.enabled && (p == .gem ? $0.ident=="send_button" : ["发送消息","Send message"].contains(where:$0.label.hasPrefix)) }
        send=matches.count==1 ? matches.first : nil
        rows=entries.filter{!CFEqual($0.el,f.el) && ["AXStaticText","AXButton","AXHeading","AXTextArea"].contains($0.role)}.map{item in
            if item.ident=="copy-button" {return "复制回答"}
            return (item.value.isEmpty ? item.label : item.value).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        transcript=entries.filter{!CFEqual($0.el,f.el) && ["AXStaticText","AXTextArea","AXHeading","AXGroup"].contains($0.role)}.map{$0.value.isEmpty ? $0.label : $0.value}.joined(separator:"\n")
    }
    func check(_ p:Player,_ previous:String?) throws {
        guard !busy,field.value.isEmpty else {throw Issue("\(p.rawValue) 正在生成或已有草稿，未覆盖内容。")}
        if let old=previous {
            guard transcript.contains("END"+old) || transcript.contains("END "+old) || transcript.contains("辩论场 "+old) else {throw Issue("\(p.rawValue) 会话已变化或上次标记不可见，已暂停。")}
        }else{
            let t=title.trimmingCharacters(in:.whitespacesAndNewlines)
            let blank=p == .gem ? ["Gemini - 新对话","Gemini - New chat","Gemini","新对话","New chat","Gemini - 新聊天"].contains(t) : ["DeepSeek Harness","新建会话 — DeepSeek Harness","New session — DeepSeek Harness"].contains(t)
            guard blank && !transcript.contains("【材料开始】") && !hasReply else {throw Issue("请在 \(p.rawValue) 中新建空白对话。不会自动打开或修改旧聊天。")}
        }
    }
}
func foreground()->pid_t? {NSWorkspace.shared.frontmostApplication?.processIdentifier}
@MainActor func sendSilent(_ t:Ticket, previous:String?, pinned:AXUIElement?, allowPaste:Bool, pressed:()->Void) async throws -> AXUIElement {
    guard let front=foreground() else {throw Issue("无法确认当前前台窗口。")}
    let a=try Panel(t.player)
    if let w=pinned,!CFEqual(w,a.win){throw Issue("聊天窗口已更换，请手动确认。")}
    let retryDraft = !a.busy && sameDraft(a.field.value,t.prompt) && pinned != nil
    if !retryDraft {try a.check(t.player,previous)}
    try Task.checkCancellation()
    guard front==foreground() else {throw Issue("前台应用已变化，未发送。")}
    let field=a.field.el
    if !retryDraft {
    if t.player == .deep && allowPaste {
        try await pasteDeep(t,panel:a,front:front)
    }else{
    var attr=t.player == .deep ? "AXSelectedText" : "AXValue"
    var canSet=DarwinBoolean(false)
    if attr=="AXSelectedText" {
        if AXUIElementIsAttributeSettable(field,attr as CFString,&canSet) != .success || !canSet.boolValue {attr="AXValue"}
    }
    guard AXUIElementIsAttributeSettable(field,attr as CFString,&canSet) == .success,canSet.boolValue,
          AXUIElementSetAttributeValue(field,attr as CFString,t.prompt as CFString) == .success else {
        throw Issue("\(t.player.rawValue) 不接受静默写入。可启用临时前台补救后继续。")
    }
    try await Task.sleep(nanoseconds:450_000_000)
    }
    }
    var b=try Panel(t.player)
    for _ in 0..<5 {
        if b.send != nil && sameDraft(b.field.value,t.prompt){break}
        try await Task.sleep(nanoseconds:240_000_000)
        b=try Panel(t.player)
    }
    try Task.checkCancellation()
    guard CFEqual(a.win,b.win), !b.busy, sameDraft(b.field.value,t.prompt), let button=b.send, front==foreground() else {
        throw Issue("无法确认草稿、发送按钮或前台焦点。请检查应用内草稿，避免重复粘贴。")
    }
    pressed()
    guard AXUIElementPerformAction(button.el,kAXPressAction as CFString) == .success else {throw Issue("发送状态不明，请先检查对话，避免重复发送。")}
    try await Task.sleep(nanoseconds:350_000_000)
    guard front==foreground() else {throw Issue("发送后前台应用发生变化，已暂停。可继续读取或手动接力。")}
    return a.win
}

// A single paste goes to the verified Harness process only. No global keystroke.
@MainActor func pasteDeep(_ t:Ticket, panel:Panel, front:pid_t) async throws {
    var pid:pid_t=0
    guard t.player == .deep,AXUIElementGetPid(panel.field.el,&pid) == .success,
          NSRunningApplication(processIdentifier:pid)?.bundleIdentifier==Player.deep.bundle,
          panel.field.value.isEmpty,!panel.busy,front==foreground() else {throw Issue("DeepSeek 输入状态已变化，未粘贴。")}
    let field=panel.field.el
    if attribute(field,"AXFocused") as? Bool != true {
        _=AXUIElementPerformAction(field,kAXPressAction as CFString)
        try await Task.sleep(nanoseconds:160_000_000)
    }
    if attribute(field,"AXFocused") as? Bool != true {
        guard AXUIElementSetAttributeValue(field,"AXFocused" as CFString,kCFBooleanTrue) == .success else {throw Issue("无法定位 DeepSeek 输入框，请先点一下空白输入框再继续。")}
        try await Task.sleep(nanoseconds:180_000_000)
    }
    let checked=try Panel(.deep)
    guard CFEqual(panel.win,checked.win),CFEqual(field,checked.field.el),!checked.busy,checked.field.value.isEmpty,
          attribute(field,"AXFocused") as? Bool == true,foreground()==front else {throw Issue("无法确认 DeepSeek 输入焦点，已暂停。")}
    let pb=NSPasteboard.general
    let count=pb.changeCount
    var saved=[NSPasteboardItem]()
    let types:Set<String>=["public.utf8-plain-text","public.utf16-external-plain-text","public.utf16-plain-text","public.rtf","public.html","public.url","NSStringPboardType","NeXT Rich Text Format v1.0 pasteboard type","Apple HTML pasteboard type"]
    for item in pb.pasteboardItems ?? [] {
        let clone=NSPasteboardItem()
        for type in item.types {
            guard (types.contains(type.rawValue) || ["org.nspasteboard.source","com.apple.traditional-mac-plain-text","com.apple.utf8-plain-text","public.text","public.plain-text"].contains(type.rawValue)),let data=item.data(forType:type),data.count<=2_000_000,clone.setData(data,forType:type) else {throw Issue("剪贴板含特殊内容，已保留。可先复制一小段普通文字再继续。")}
        }
        saved.append(clone)
    }
    try Task.checkCancellation()
    guard let down=CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),
          let up=CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false),pb.changeCount==count,
          foreground()==front,attribute(field,"AXFocused") as? Bool == true,
          (attribute(field,"AXValue") as? String)?.isEmpty == true else {throw Issue("输入框或剪贴板发生变化，未粘贴。")}
    down.flags = .maskCommand;up.flags = .maskCommand
    pb.clearContents()
    let ok=pb.setString(t.prompt,forType:.string)
    let owned=pb.changeCount
    defer {
        if pb.changeCount==owned {
            pb.clearContents()
            if !saved.isEmpty {_=pb.writeObjects(saved)}
        }
    }
    guard ok,pb.string(forType:.string)==t.prompt else {throw Issue("临时粘贴失败，未发送。")}
    down.postToPid(pid);up.postToPid(pid)
    try await Task.sleep(nanoseconds:650_000_000)
}
@MainActor func deliver(_ t:Ticket,previous:String?,pinned:AXUIElement?,allowPaste:Bool,assist:Bool,pressed:()->Void) async throws -> AXUIElement {
    var attempted=false
    var restore:NSRunningApplication?
    var brought:NSRunningApplication?
    defer {
        if let app=brought, app.isActive, let prior=restore,!prior.isTerminated {
            _=prior.activate(options:[])
        }
    }
    for attempt in 0..<4 {
        try Task.checkCancellation()
        do {
            let current=try Panel(t.player)
            guard let pin=pinned,CFEqual(current.win,pin) else {throw Issue("原聊天窗口已更换，停止投递。")}
            if current.field.value.isEmpty && current.transcript.contains("辩论场 "+t.tag) && (current.busy || t.answer(current.transcript) != nil || current.transcript.contains("【材料结束】")){
                pressed();return pin
            }
            if current.busy {throw Issue("对方正在生成，稍后继续。")}
            if !current.field.value.isEmpty && !sameDraft(current.field.value,t.prompt){throw Issue("输入框有其他草稿，已保留。")}
            if attempt==2 && assist && !current.busy {
                if current.field.value.isEmpty {try current.check(t.player,previous)}
                var pid:pid_t=0
                guard AXUIElementGetPid(current.win,&pid) == .success,
                      let app=NSRunningApplication(processIdentifier:pid),app.bundleIdentifier==t.player.bundle else {throw Issue("目标应用变化，未切换。")}
                if !app.isActive {
                    restore=NSWorkspace.shared.frontmostApplication
                    brought=app
                    _=app.activate(options:[])
                    try await Task.sleep(nanoseconds:500_000_000)
                }
            }
            return try await sendSilent(t,previous:previous,pinned:pinned,allowPaste:allowPaste){
                attempted=true;pressed()
            }
        } catch {
            try Task.checkCancellation()
            if attempted {
                // The button may already have sent the turn. Never press it twice.
                if let w=pinned {return w}
                throw error
            }
            if attempt==3 {throw error}
            try await Task.sleep(nanoseconds:UInt64(attempt+1)*600_000_000)
        }
    }
    throw Issue("未确认投递。")
}
