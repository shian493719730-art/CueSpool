import Foundation

/// 本机离线提示词优化：不联网、不依赖任何 API 密钥。
/// 复用 BriefReading 的关键词解析与 Style 的风格知识库，
/// 把一句话扩充成结构完整的配乐提示词，保留原文与原有语言。
enum LocalPromptPolisher {
    static func polish(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let reading = BriefReading(trimmed)
        let style = supplementaryStyle(for: trimmed) ?? reading.style
        let profile = style.profile

        var lines: [String] = [trimmed, ""]
        lines.append("风格：\(style.rawValue)（\(profile.english)）· 约 \(profile.tempo) BPM · 纯器乐")
        lines.append("配器：\(profile.instruments)（\(instrumentNames(profile))）")
        if let scene = reading.scene {
            lines.append("场景：\(scene.rawValue) · 感觉：\(profile.listening)")
        } else {
            lines.append("感觉：\(profile.listening)")
        }
        switch profile.feel {
        case .calm, .spacious, .sad:
            lines.append("结构：舒缓推进，以和声或织体变化作推进，尾音自然消散")
        default:
            lines.append("结构：主旋律与和声尽早出现，前段安排桥段，前半段第一次高潮")
        }
        return lines.joined(separator: "\n")
    }

    /// BriefReading 未覆盖的常见题材关键词；首个命中生效，都不命中时回落到 BriefReading 的推荐。
    private static let genreKeywords: [(Style, [String])] = [
        (.intro, ["片头", "开场", "intro", "opening"]),
        (.outro, ["片尾", "结尾曲", "outro", "ending"]),
        (.transition, ["转场", "transition"]),
        (.guofeng, ["国风", "古风", "古筝", "竹笛", "山水", "chinese"]),
        (.neon, ["电子", "赛博", "霓虹", "cyberpunk", "edm", "synthwave"]),
        (.rock, ["摇滚", "rock"]),
        (.jazz, ["爵士", "jazz", "swing"]),
        (.folk, ["民谣", "指弹", "folk", "fingerstyle"]),
        (.epic, ["史诗", "管弦", "宏大", "epic", "orchestral", "cinematic"]),
        (.lofi, ["lofi", "lo-fi", "学习", "专注", "写作业", "study", "chill"]),
        (.children, ["八音盒", "儿童", "童趣", "music box", "kids"]),
        (.festival, ["节庆", "春节", "过年", "锣鼓", "festival"]),
        (.drive, ["热血", "运动", "健身", "激励", "hype", "workout", "gym", "sport"]),
        (.mystery, ["悬疑", "推理", "惊悚", "mystery", "thriller"]),
        (.tense, ["追逐", "倒计时", "chase", "tension"]),
        (.sadness, ["悲伤", "伤感", "emo", "sad"]),
        (.healing, ["治愈", "冥想", "睡前", "healing", "meditation"]),
        (.comedy, ["喜剧", "搞笑", "俏皮", "comedy", "funny"]),
        (.ad, ["广告", "带货", "advert", "commercial"]),
    ]

    private static func supplementaryStyle(for input: String) -> Style? {
        let lowered = input.lowercased()
        return genreKeywords.first { entry in
            entry.1.contains { lowered.contains($0) }
        }?.0
    }

    private static func instrumentNames(_ profile: StyleProfile) -> String {
        [profile.lead.english, profile.harmony.english, profile.bass?.english]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}
