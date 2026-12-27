import Foundation

@MainActor enum Summary {
    nonisolated static let tool="/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
    static func run(_ t:Ticket, executable:String=tool) async throws -> String {
        let fm=FileManager.default
        guard fm.isExecutableFile(atPath:executable) else {throw Issue("未找到 ChatGPT 自带的 Codex，请改选其他评委。")}
        let root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir=root.appendingPathComponent("room")
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:root)}
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        let input=root.appendingPathComponent("request")
        let output=root.appendingPathComponent("result")
        let status=root.appendingPathComponent("status")
        let prompt=t.prompt.components(separatedBy:"请将正文夹在两个标记之间。").dropLast().joined(separator:"请将正文夹在两个标记之间。")+"\n只输出评分两行和点评正文，不要添加编号。"
        try Data(prompt.utf8).write(to:input)
        fm.createFile(atPath:status.path,contents:nil)
        func invoke(_ args:[String],limit:Int,login:Bool=false) async throws {
            try Task.checkCancellation()
            let p=Process()
            p.executableURL=URL(fileURLWithPath:executable)
            p.arguments=args;p.currentDirectoryURL=dir
            p.environment=ProcessInfo.processInfo.environment.filter{["HOME","USER","LOGNAME","LANG","TMPDIR","PATH","SHELL"].contains($0.key)}
            let fd=try FileHandle(forReadingFrom:input)
            let log=try FileHandle(forWritingTo:status)
            defer {try? fd.close();try? log.close()}
            p.standardInput=login ? FileHandle.nullDevice : fd
            p.standardOutput=login ? log : FileHandle.nullDevice
            p.standardError=login ? log : FileHandle.nullDevice
            try p.run()
            defer {if p.isRunning {p.terminate()}}
            for _ in 0..<(limit*5) {
                try await Task.sleep(nanoseconds:200_000_000)
                if !p.isRunning {
                    if p.terminationStatus != 0 {throw Issue(login ? "请登录 ChatGPT 后重试，或切换评委。" : "GPT 评审未完成。请检查 ChatGPT 连接及 Codex 额度，可切换评委。")}
                    return
                }
            }
            throw Issue("ChatGPT 响应超时，已保留辩论记录。")
        }
        try await invoke(["login","status"],limit:12,login:true)
        guard (try String(contentsOf:status,encoding:.utf8)).contains("Logged in using ChatGPT") else {throw Issue("未确认 ChatGPT 登录方式，未提交辩论记录。")}
        try await invoke(["exec","--ephemeral","--skip-git-repo-check","--sandbox","read-only","--ignore-user-config","--no-read-memories","--no-subagents","--web-search","disabled","--output-last-message",output.path,"-"],limit:180)
        let text=try String(contentsOf:output,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.count<5000 else {throw Issue("GPT 没有返回可用的评审。")}
        return text
    }
}
