import SwiftUI

enum ColorLabel: String, CaseIterable, Codable, Sendable, Identifiable {
    case none, red, yellow, green, blue, purple
    var id: Self { self }

    var title: String {
        switch self {
        case .none: "无标签"
        case .red: "红色"
        case .yellow: "黄色"
        case .green: "绿色"
        case .blue: "蓝色"
        case .purple: "紫色"
        }
    }
    var tint: Color {
        switch self {
        case .none: Palette.secondary
        case .red: .red
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        }
    }
}

enum Hotkey: String, CaseIterable, Identifiable {
    case keep, reject, reset, grid, preview, immersive, cycleLabel
    case analyze, sidebar, details, eyes, zoom, lock, reverse, finish, skip, nextSkipped
    var id: String { rawValue }
    var title: String {
        switch self {
        case .analyze: "开始 / 暂停 / 继续分析或查看结果"
        case .sidebar: "图库侧栏"
        case .details: "文件与拍摄参数"
        case .eyes: "眼部复核"
        case .zoom: "放大 / 适合窗口"
        case .lock: "锁定切图缩放"
        case .reverse: "反转顺序"
        case .finish: "完成本轮当前照片"
        case .skip: "本轮跳过"
        case .nextSkipped: "回看本轮跳过项"
        case .keep: "保留"
        case .reject: "淘汰"
        case .reset: "重置标记"
        case .grid: "网格"
        case .preview: "大图"
        case .immersive: "沉浸全屏"
        case .cycleLabel: "切换颜色标签"
        }
    }
    var standard: String {
        switch self {
        case .keep: "1"
        case .reject: "2"
        case .reset: "0"
        case .grid: "g"
        case .preview: "p"
        case .immersive: "f"
        case .cycleLabel: "c"
        case .analyze: "a"
        case .sidebar: "b"
        case .details: "i"
        case .eyes: "e"
        case .zoom: "z"
        case .lock: "l"
        case .reverse: "v"
        case .finish: "d"
        case .skip: "s"
        case .nextSkipped: "j"
        }
    }
    static let allowed = Array("0123456789abcdefghijklmnopqrstuvwxyz").map(String.init)
}

@MainActor @Observable
final class KeyMap {
    private(set) var keys: [String: String]
    private let defaults: UserDefaults
    private static let identifier = "PhotoPick.shortcuts"
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Reserve existing user assignments before filling newly introduced defaults.
        let saved = defaults.dictionary(forKey: Self.identifier) as? [String: String] ?? [:]
        var resolved = [String:String]()
        var used = Set<String>()
        for action in Hotkey.allCases {
            if let key = saved[action.id], Hotkey.allowed.contains(key), used.insert(key).inserted {
                resolved[action.id] = key
            }
        }
        for action in Hotkey.allCases where resolved[action.id] == nil && used.insert(action.standard).inserted {
            resolved[action.id] = action.standard
        }
        for action in Hotkey.allCases where resolved[action.id] == nil {
            if let free = Hotkey.allowed.first(where: { !used.contains($0) }) {
                resolved[action.id] = free
                used.insert(free)
            }
        }
        keys = resolved
    }
    func key(_ action: Hotkey) -> String { keys[action.id] ?? action.standard }
    func action(_ key: String) -> Hotkey? { Hotkey.allCases.first { self.key($0) == key } }
    func bind(_ action: Hotkey, to value: String) {
        guard Hotkey.allowed.contains(value), key(action) != value else { return }
        let old = key(action)
        if let other = self.action(value) { keys[other.id] = old }
        keys[action.id] = value
        defaults.set(keys, forKey: Self.identifier)
    }
    func reset() { keys = [:]; defaults.removeObject(forKey: Self.identifier) }
}

enum PhotoPairs {
    static func matches(_ photos: [Photo]) -> [Photo.ID: Photo.ID] {
        let eligible = photos.filter { ["JPG","JPEG","JPE"].contains($0.format) || PhotoLibrary.isRaw($0.url) }
        let groups = Dictionary(grouping: eligible) {
            $0.subfolder + "/" + $0.url.deletingPathExtension().lastPathComponent.lowercased()
        }
        var result: [Photo.ID: Photo.ID] = [:]
        for group in groups.values where group.count == 2 && PhotoLibrary.isRaw(group[0].url) != PhotoLibrary.isRaw(group[1].url) {
            result[group[0].id] = group[1].id
            result[group[1].id] = group[0].id
        }
        return result
    }
}
