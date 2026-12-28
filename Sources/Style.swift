import Foundation

enum Voice:String,CaseIterable,Codable {
    case natural="自然对谈", wit="幽默脱口秀", cross="犀利质询", story="故事派", analysis="理性分析", socratic="苏格拉底式", mixed="自由变奏"
    var cue:String {
        switch self {
        case .natural:return "像面对面聊天，清楚直接，有自己的态度，省去套话。"
        case .wit:return "像即兴脱口秀，用一个意外的反差或比喻让人会心一笑。笑点服务论证，不挖苦人。"
        case .cross:return "像交叉质询，抓住一个关键漏洞或代价，短句推进，追问要具体。只质疑观点。"
        case .story:return "以一个具体人物的抉择或微小场景展开，点出它与命题的联系。虚构的场景要明确是假设。"
        case .analysis:return "拆解前提和因果关系，比较两种方案的实际后果，冷静陈述，不念提纲。"
        case .socratic:return "用逐层追问检验一个隐含假设，给出自己的答案，让问题真正推动论证。"
        case .mixed:return ""
        }
    }
}
enum Rigor:String,CaseIterable,Codable {
    case casual="轻松口语", balanced="清晰论证", strict="学术严谨"
    var cue:String {
        switch self {
        case .casual:return "多用日常短句和直观类比，少用术语。"
        case .balanced:return "说清主张和理由，用事实、案例或推理支撑，并指出适用条件。"
        case .strict:return "准确界定关键概念，明确前提、推理和结论，区分事实、推断和价值判断，主动说明证据局限或反例。"
        }
    }
}
enum Length:String,CaseIterable,Codable {
    case short="短辩", standard="常规", long="深入"
    var range:String {switch self {case .short:return "50 至 90";case .standard:return "100 至 200";case .long:return "220 至 350"}}
}
struct Style:Codable,Equatable {
    var voice:Voice = .natural
    var rigor:Rigor = .balanced
    var length:Length = .standard
    func instruction(index:Int,after:Bool,seed:Int,opening:Bool=false)->String{
        let voices=Voice.allCases.filter{$0 != .mixed}
        let chosen=voice == .mixed ? voices[(seed+index)%voices.count] : voice
        let tone=chosen.cue+rigor.cue+"不要捏造数据、引文或来源。"
        if after {return tone+"用不超过 120 字回应赛果，可谈一个意外收获、不同意见或下次的改进。"}
        let moves=["从一个容易忽略的前提切入","用一个边界情况检验观点","比较现实中两种选择的代价","暂时承认对方最有力的一点，再解释分歧","换一个受影响者的视角","构造一个思想实验","指出哪种证据会让自己改变看法","换一个时间尺度重新衡量问题"]
        let lead=opening ? "开篇立论" : "回应对方最新发言中最值得讨论的具体观点"
        let options=opening ? [0,1,2,4,5,7] : Array(moves.indices)
        let move=moves[options[(seed+index)%options.count]]
        return tone+lead+"。这次可以"+move+"。结合已有交锋，避免重复用过的事例、开头和句式，不必固定为先反驳再举例。仅写本次中文发言，约"+length.range+"字。"
    }
}
