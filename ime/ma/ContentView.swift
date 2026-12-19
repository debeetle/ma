//
//  ContentView.swift
//  ma
//
//  Created by chaoyi on 10/21/26.
//
//  练习 App，两种：练字（出一个字，用「码」键盘打出它的虎码）和练字根（出一个字根，在屏幕键盘上点它在哪个键）。
//  字表、字根表都来自 tiger_index.plist，和键盘用的是同一份索引。
//

import SwiftUI
import Combine
import UIKit
import CoreText

final class PracticeModel: ObservableObject {
    enum Feedback { case none, right, wrong }

    struct Item: Identifiable {
        let char: String
        let code: String
        /// 拆字理由，如「石 m · 马 nm」；拆分表里对不上的字没有
        let split: String?
        var id: String { char }
    }

    /// 字表大小（按常用程度取前 N 个字）
    @Published var poolSize = 300 { didSet { if oldValue != poolSize { restart() } } }
    @Published private(set) var current: Item?
    @Published private(set) var feedback: Feedback = .none
    /// 编码和拆字理由是否显示：按了「提示」「不会」、打错，或打对之后才显示，平时只出字
    @Published private(set) var revealed = false

    private var all: [Item] = []      // 全部有全码的字，按常用程度降序
    private var order: [Item] = []    // 本轮出字顺序
    private var index = 0
    private var progress = 0          // 已经出过多少个字（含复习）
    /// 打错或按「不会」的字 -> (间隔, 下次出现时已出字数)。每答对一次间隔翻倍，超过 60 就出列
    private var review: [String: (interval: Int, due: Int)] = [:]
    private var advancing = false     // 打对或「不会」之后、切下一个字之前

    init() {
        all = Self.load()
        restart()
    }

    /// 字表来自 tiger_index.plist（由 data/build_index.py 从码表预先算好）：
    /// order 是按常用程度排好的字，full 是字 -> 全码，split 是字 -> 拆字理由
    private static func load() -> [Item] {
        guard let url = Bundle.main.url(forResource: "tiger_index", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let order = root["order"] as? String, let full = root["full"] as? [String: String],
              let split = root["split"] as? [String: String] else {
            return []
        }
        return order.map { Item(char: String($0), code: full[String($0)] ?? "", split: split[String($0)]) }
    }

    private func restart() {
        order = all.prefix(poolSize).shuffled()
        index = 0
        progress = 0
        review = [:]
        advancing = false
        show()
    }

    /// 出下一个字：到了时间的复习字优先，否则按顺序取
    private func show() {
        guard !order.isEmpty else { current = nil; return }
        progress += 1
        if let due = review.first(where: { $0.value.due <= progress })?.key,
           let item = order.first(where: { $0.char == due }) {
            current = item
        } else {
            if index >= order.count { order.shuffle(); index = 0 }
            current = order[index]
            index += 1
        }
        feedback = .none
        revealed = false
        revealedBeforeAnswer = false
    }

    private func advance(after seconds: Double) {
        advancing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.advancing = false
            self?.show()
        }
    }

    /// 把这个字安排到几个字之后再出现
    private func schedule(_ item: Item, interval: Int) {
        review[item.char] = (interval, progress + interval)
    }

    /// 键盘上屏了一个字
    func typed(_ char: String) {
        guard !advancing, let item = current else { return }
        if char == item.char {
            feedback = .right
            revealed = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if revealedBeforeAnswer {                 // 看过答案才打对的，隔几个字还要再来一次
                schedule(item, interval: review[item.char]?.interval ?? 4)
            } else if let r = review[item.char] {     // 复习答对：间隔翻倍
                let next = r.interval * 2
                if next > 60 { review[item.char] = nil } else { schedule(item, interval: next) }
            }
            advance(after: 0.9)
        } else {
            feedback = .wrong
            revealed = true
            revealedBeforeAnswer = true
            schedule(item, interval: 4)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private var revealedBeforeAnswer = false   // 当前这个字是不是先看了答案

    /// 显示编码和拆字理由，这个字留着继续打
    func hint() {
        guard !advancing, current != nil else { return }
        revealed = true
        revealedBeforeAnswer = true
    }

    /// 不会：显示编码和拆字理由，停一会儿换下一个；这个字过几个会再来
    func skip() {
        guard !advancing, let item = current else { return }
        revealed = true
        schedule(item, interval: 4)
        advance(after: 2.5)
    }
}

struct ContentView: View {
    enum Mode { case characters, roots }
    @State private var mode = Mode.characters

    var body: some View {
        VStack(spacing: 0) {
            Picker("练什么", selection: $mode) {
                Text("练字").tag(Mode.characters)
                Text("练字根").tag(Mode.roots)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)
            if mode == .characters {
                CharacterPracticeView()
            } else {
                RootPracticeView()
            }
        }
    }
}

struct CharacterPracticeView: View {
    @StateObject private var model = PracticeModel()

    var body: some View {
        VStack(spacing: 0) {
            Picker("字表", selection: $model.poolSize) {
                Text("常用 300").tag(300)
                Text("1000").tag(1000)
                Text("3000").tag(3000)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer(minLength: 24)

            Text(model.current?.char ?? "码表没加载")
                .font(.system(size: 160, weight: .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            // 编码和拆字理由：显示出来之后留在屏幕上，直到换下一个字
            Text(model.revealed ? (model.current?.split ?? "无拆字理由") : " ")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .padding(.top, 8)
            Text(model.revealed ? (model.current?.code ?? "") : " ")
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .foregroundStyle(model.feedback == .wrong ? Color.red : Color.secondary)
                .padding(.top, 4)
                .animation(.none, value: model.revealed)
            Spacer(minLength: 24)

            // 输入框：系统给的带边框样式在深色模式下边框色不对，这里自己画一层随主题变的底色
            TypingField(onCharacter: model.typed)
                .frame(height: 44)
                .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal)
            HStack(spacing: 12) {
                Button("提示") { model.hint() }
                Button("不会") { model.skip() }
            }
            .buttonStyle(.bordered)
            .disabled(model.current == nil)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Color.clear.frame(height: 12)

        }
    }
}

/// 一上屏就拿焦点来唤起键盘的输入框（页面刚创建时还没显示，那时取焦点会失败）
final class FocusTextField: UITextField {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }
}

/// 接收键盘输入的输入框：把上屏的字符逐个交给 onCharacter。
/// 编码还在组字（带下划线）时不处理，只看最终上屏的字
struct TypingField: UIViewRepresentable {
    let onCharacter: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCharacter: onCharacter) }

    func makeUIView(context: Context) -> FocusTextField {
        let field = FocusTextField(frame: .zero)
        field.font = .systemFont(ofSize: 18)
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.delegate = context.coordinator
        field.placeholder = "输入编码"
        field.borderStyle = .none
        field.textAlignment = .center
        field.backgroundColor = .clear
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.inputAccessoryView = UIView()
        return field
    }

    func updateUIView(_ field: FocusTextField, context: Context) {
        context.coordinator.onCharacter = onCharacter
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var onCharacter: (String) -> Void
        init(onCharacter: @escaping (String) -> Void) { self.onCharacter = onCharacter }

        @objc func changed(_ field: UITextField) {
            // 组字中的编码是标记文本，等它上屏再说
            guard field.markedTextRange == nil, let text = field.text else { return }
            field.text = ""
            for ch in text where ch != " " && ch != "\n" { onCharacter(String(ch)) }
        }
    }
}

// MARK: - 练字根

final class RootPracticeModel: ObservableObject {
    struct Item: Identifiable {
        let root: String
        let key: String
        var id: String { key + root }   // 同一个字根可以出现在几个键上，用"键+字根"区分
    }

    enum Answer { case none, right, wrong }

    /// 练多少个字根（取字根图上的前 N 个；0 = 全部）
    @Published var poolSize = 100 { didSet { if oldValue != poolSize { restart() } } }
    @Published private(set) var current: Item?
    @Published private(set) var answer: Answer = .none
    /// 答错后显示的正确键
    @Published private(set) var shownKey: String?

    private var all: [Item] = []      // 官方字根图上的全部字根
    private var order: [Item] = []
    private var index = 0
    private var progress = 0
    /// 点错的字根（键+字根）-> (间隔, 下次出现时已出的个数)。每答对一次间隔翻倍，超过 60 就出列
    private var review: [String: (interval: Int, due: Int)] = [:]
    private var advancing = false

    init() {
        all = Self.load()
        restart()
    }

    /// 字根表来自索引的 rootChart（官方字根图）：键 -> "目 田t 牛n …"，字根后面跟的是它的小码。
    /// 系统字体画不出的字根不练（练了也认不出）
    private static func load() -> [Item] {
        guard let url = Bundle.main.url(forResource: "tiger_index", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let chart = root["rootChart"] as? [String: String] else {
            return []
        }
        let font = UIFont.systemFont(ofSize: 150) as CTFont
        return "qwertyuiopasdfghjklzxcvbnm".flatMap { key -> [Item] in
            (chart[String(key)] ?? "").split(separator: " ").map { Item(root: String($0.first!), key: String(key)) }
        }.filter { canRender($0.root, font: font) }
    }

    private static func canRender(_ text: String, font: CTFont) -> Bool {
        var chars = Array(text.utf16)
        let fallback = CTFontCreateForString(font, text as CFString, CFRange(location: 0, length: chars.count))
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        return CTFontGetGlyphsForCharacters(fallback, &chars, &glyphs, chars.count)
    }

    private func restart() {
        order = poolSize == 0 ? all : all.prefix(poolSize).shuffled()
        index = 0
        progress = 0
        review = [:]
        advancing = false
        show()
    }

    private func show() {
        guard !order.isEmpty else { current = nil; return }
        progress += 1
        if let due = review.first(where: { $0.value.due <= progress })?.key,
           let item = order.first(where: { $0.id == due }) {
            current = item
        } else {
            if index >= order.count { order.shuffle(); index = 0 }
            current = order[index]
            index += 1
        }
        answer = .none
        shownKey = nil
    }

    private func advance(after seconds: Double) {
        advancing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.advancing = false
            self?.show()
        }
    }

    private func schedule(_ item: Item, interval: Int) {
        review[item.id] = (interval, progress + interval)
    }

    /// 在屏幕键盘上点了某个键
    func tap(_ key: String) {
        guard !advancing, let item = current else { return }
        if key == item.key {
            answer = .right
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if let r = review[item.id] {
                let next = r.interval * 2
                if next > 60 { review[item.id] = nil } else { schedule(item, interval: next) }
            }
            advance(after: 0.5)
        } else {
            answer = .wrong
            shownKey = item.key
            schedule(item, interval: 4)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}

struct RootPracticeView: View {
    @StateObject private var model = RootPracticeModel()
    private let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]

    var body: some View {
        VStack(spacing: 0) {
            Picker("练多少", selection: $model.poolSize) {
                Text("前 100").tag(100)
                Text("全部").tag(0)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer(minLength: 16)

            Text(model.current?.root ?? "字根表没加载")
                .font(.system(size: 150, weight: .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 40)
                .padding(.top, 8)
            Text(model.answer == .wrong ? "在 \(model.shownKey ?? "") 键" : " ")
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .foregroundStyle(.red)
                .padding(.top, 4)

            Spacer(minLength: 16)

            // 屏幕上的键盘：点你认为这个字根所在的键
            VStack(spacing: 10) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row.map(String.init), id: \.self) { key in
                            Button { lastTapped = key; model.tap(key) } label: {
                                Text(key)
                                    .font(.system(size: 22))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .background(keyBackground(key), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(keyForeground(key))
                        }
                    }
                    .padding(.horizontal, row == rows[1] ? 18 : row == rows[2] ? 40 : 6)
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func keyBackground(_ key: String) -> Color {
        guard let item = model.current else { return Color.primary.opacity(0.08) }
        switch model.answer {
        case .none: return Color.primary.opacity(0.08)
        case .right: return key == item.key ? .green.opacity(0.6) : Color.primary.opacity(0.08)
        case .wrong: return key == item.key ? .green.opacity(0.6) : key == lastTapped ? .red.opacity(0.5) : Color.primary.opacity(0.08)
        }
    }

    private func keyForeground(_ key: String) -> Color {
        guard let item = model.current, model.answer != .none, key == item.key else { return .primary }
        return .white
    }

    @State private var lastTapped = ""
}
