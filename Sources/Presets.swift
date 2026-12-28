import Foundation
import Security

struct Setup:Codable,Equatable {
    var connections:Connections
    var pro:Player
    var host:Player
    var rounds:Int
    var positive:Style
    var negative:Style
    var automatic:Bool
    var paste:Bool
    var assist:Bool
    var remember:Bool
    var endpoints:[Endpoint] { [connections.first,connections.second,connections.judge] }
    var secrets:[String] {endpoints.map{$0.service == .api ? $0.key : ""}}
    var addresses:[String] {endpoints.map(\.base)}
    func validateForStorage() throws {
        for e in endpoints {
            if !e.base.isEmpty {
                guard let c=URLComponents(string:e.base), c.password==nil,c.user==nil,c.query==nil,c.fragment==nil else {
                    throw Issue("接口地址不能含账号、密码、查询参数或片段。")
                }
            }
        }
        guard (1...50).contains(rounds),
              (pro == .positive && host == .referee) || (Player.debaters.contains(pro) && Player.desktop.contains(host)) else {throw Issue("预设的角色或轮数无效。")}
    }
}
struct Entry:Identifiable,Codable {
    let id:UUID
    let name:String
    var setup:Setup
    var secretID:UUID?
}
private struct StoredKeys:Codable {
    let addresses:[String]
    let keys:[String]
}
@MainActor final class Vault {
    #if DEBATE_SIMULATION
    var memory=[UUID:Data]()
    #else
    private func query(_ id:UUID)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.debatearena.mac.api",
         kSecAttrAccount as String:id.uuidString]
    }
    #endif
    func put(_ id:UUID,_ data:Data)throws{
        #if DEBATE_SIMULATION
        memory[id]=data
        #else
        var q=query(id)
        q[kSecValueData as String]=data
        q[kSecAttrLabel as String]="辩论场 · 模型密钥"
        guard SecItemAdd(q as CFDictionary,nil)==errSecSuccess else {throw Issue("钥匙串保存失败。请检查权限，或取消勾选记住密钥。")}
        #endif
    }
    func get(_ id:UUID)throws->Data{
        #if DEBATE_SIMULATION
        guard let data=memory[id] else {throw Issue("测试密钥不可读。")}
        return data
        #else
        var q=query(id)
        q[kSecReturnData as String]=true
        q[kSecMatchLimit as String]=kSecMatchLimitOne
        var output:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&output)==errSecSuccess,let data=output as? Data else {throw Issue("无法读取钥匙串，请允许访问或重新填写密钥。")}
        return data
        #endif
    }
    func remove(_ id:UUID)throws{
        #if DEBATE_SIMULATION
        memory[id]=nil
        #else
        let status=SecItemDelete(query(id) as CFDictionary)
        guard status==errSecSuccess || status==errSecItemNotFound else{throw Issue("无法删除钥匙串条目，请检查权限。")}
        #endif
    }
}
@MainActor final class Presets {
    static let last="上次配置"
    private let defaults:UserDefaults
    private let vault:Vault
    private let storage="debate.presets.v1"
    private(set) var all:[Entry]
    init(defaults:UserDefaults = .standard,vault:Vault?=nil){
        self.defaults=defaults;self.vault=vault ?? Vault()
        all=(try? JSONDecoder().decode([Entry].self,from:defaults.data(forKey:storage) ?? Data())) ?? []
    }
    var names:[String] { all.map(\.name).filter{$0 != Self.last}.sorted() }
    func load(_ name:String)throws->Setup {
        guard let entry=all.first(where:{$0.name==name}) else {throw Issue("找不到该预设。")}
        var s=entry.setup
        try s.validateForStorage()
        if let id=entry.secretID {
            let keys=try JSONDecoder().decode(StoredKeys.self,from:vault.get(id))
            guard s.remember,keys.addresses==s.addresses,keys.keys.count==3 else {throw Issue("接口地址已变化，已阻止加载密钥。")}
            s.connections.first.key=keys.keys[0]
            s.connections.second.key=keys.keys[1]
            s.connections.judge.key=keys.keys[2]
        }
        return s
    }
    func save(_ name:String,setup:Setup)throws {
        try setup.validateForStorage()
        let old=all.first{$0.name==name}
        var id:UUID?
        if setup.remember && setup.secrets.contains(where:{!$0.isEmpty}) {
            let keys=try JSONEncoder().encode(StoredKeys(addresses:setup.addresses,keys:setup.secrets))
            if let prior=old?.secretID,let existing=try? JSONDecoder().decode(StoredKeys.self,from:vault.get(prior)),existing.addresses==setup.addresses,existing.keys==setup.secrets {
                id=prior
            } else {
                let new=UUID();try vault.put(new,keys);id=new
            }
        }
        let clean=try JSONDecoder().decode(Setup.self,from:JSONEncoder().encode(setup))
        var next=all.filter{$0.name != name}
        next.append(Entry(id:old?.id ?? UUID(),name:name,setup:clean,secretID:id))
        let encoded=try JSONEncoder().encode(next)
        if let prior=old?.secretID, prior != id {
            do {try vault.remove(prior)} catch {if let id {try? vault.remove(id)};throw error}
        }
        defaults.set(encoded,forKey:storage);all=next
    }
    func delete(_ name:String)throws{
        if let id=all.first(where:{$0.name==name})?.secretID {try vault.remove(id)}
        let next=all.filter{$0.name != name}
        defaults.set(try JSONEncoder().encode(next),forKey:storage);all=next
    }
}
