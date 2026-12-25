import Foundation

/// Local Traditional/Simplified Chinese converter backed by Foundation's ICU
/// transform plus common anime/danmaku phrase normalization. Used to switch
/// cached timelines immediately without waiting for a server `chConvert` fetch.
public enum ChineseTextConverter {
    private static let simplifiedPhrases: [(String, String)] = [
        ("軟體", "软件"), ("硬體", "硬件"), ("網路", "网络"), ("網絡", "网络"),
        ("螢幕", "屏幕"), ("滑鼠", "鼠标"), ("資訊", "信息"), ("預設", "默认"),
        ("動畫", "动画"), ("漫畫", "漫画"), ("彈幕", "弹幕"), ("劇透", "剧透"),
        ("結局", "结局"), ("聲優", "声优"), ("監督", "监督"), ("製作", "制作"),
        ("畫質", "画质"), ("畫面", "画面"), ("聲音", "声音"), ("字幕", "字幕"),
        ("發送", "发送"), ("時間軸", "时间轴"), ("片頭", "片头"), ("片尾", "片尾"),
        ("完結", "完结"), ("連載", "连载"), ("劇場版", "剧场版"), ("蘿莉", "萝莉"),
    ]

    private static let traditionalPhrases: [(String, String)] = [
        ("软件", "軟體"), ("硬件", "硬體"), ("网络", "網路"), ("屏幕", "螢幕"),
        ("鼠标", "滑鼠"), ("默认", "預設"), ("动画", "動畫"), ("漫画", "漫畫"),
        ("弹幕", "彈幕"), ("剧透", "劇透"), ("结局", "結局"), ("声优", "聲優"),
        ("制作", "製作"), ("画质", "畫質"), ("画面", "畫面"), ("声音", "聲音"),
        ("发送", "發送"), ("时间轴", "時間軸"), ("片头", "片頭"), ("片尾", "片尾"),
        ("完结", "完結"), ("连载", "連載"), ("剧场版", "劇場版"), ("萝莉", "蘿莉"),
    ]

    public static func convert(_ text: String, to target: DanmakuTextConversion) -> String {
        guard !text.isEmpty else { return text }
        switch target {
        case .original:
            return text
        case .simplified:
            var value = text
            for (source, dest) in simplifiedPhrases where value.contains(source) {
                value = value.replacingOccurrences(of: source, with: dest)
            }
            return value.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? value
        case .traditional:
            var value = text.applyingTransform(.init("Simplified-Traditional"), reverse: false) ?? text
            for (source, dest) in traditionalPhrases where value.contains(source) {
                value = value.replacingOccurrences(of: source, with: dest)
            }
            return value
        }
    }
}
