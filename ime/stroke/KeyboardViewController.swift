//
//  KeyboardViewController.swift
//  stroke
//
//  虎码键盘：查表输入，码表 tiger_index.plist（data/ 下脚本预先算好）打包在扩展内。
//  外观对照 iOS 原生键盘（几何按 iPhone 13 mini 实测），背景交给系统画的键盘底板。
//  交互：composing 编码以标记文本显示在输入区域内，候选栏只放候选字；
// 点候选或空格上屏首选，「次选」上屏第二个候选；四码命中自动顶屏；满四码再敲先顶首选再开新编码；
// 退格长按连删；123/码 符号页，输入一键后自动回到字母页；
// shift 打出一个字母后自动还原，双击是大写锁定；shift 和 123 都是按下即生效，可以按住滑到目标键再松开；
// 字母键上滑输入符号（左上角角标），第三行六个键下滑输入对应的全角符号，滑回键内取消；
// 空格键按住不放进入移动光标状态，左右滑动移光标，松手恢复；候选行左端的收起键往下滑收起键盘。
//

import UIKit
import AudioToolbox

/// 键帽按钮。`letter` 存这个键的字母（键面标题会被临时换成符号，不能拿标题当字母用）。
/// `titleOffsetY`：原生键帽字母比 UIButton 的居中位置略高，在布局阶段自己定位
///（这是 Apple 对废弃的 titleEdgeInsets / titleRect(for:) 的替代做法）。
final class KeyButton: UIButton {
    var letter = ""
    var titleOffsetY: CGFloat = 0
    /// 让标题的墨迹（而不是字形的方框）在键帽里左右居中。标点的墨迹在字形方框的左下角，
    /// 按方框居中时看着偏左
    var centersGlyph = false
    /// 上下也按墨迹居中（默认上下用系统的排法）
    var centersGlyphVertically = false
    /// 左上角的上滑符号角标
    weak var hintLabel: UILabel?

    /// 把一段文字按墨迹居中排进 rect：先让 label 占满 rect、文字居中，
    /// 再挪动"墨迹中心偏离文字方框中心"那么多。数字、标点的墨迹在方框里偏上或偏左下，
    /// 只按方框居中会看着不居中。`vertical` 为 false 时上下仍按系统默认位置排
    private static func centerInk(of label: UILabel, font: UIFont, text: String, in rect: CGRect, vertical: Bool = true) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        // 墨迹范围，坐标系是 y 朝上、原点在基线起点
        let ink = CTLineGetImageBounds(line, nil)
        let advance = CTLineGetOffsetForStringIndex(line, text.count, nil)   // 文字方框的宽
        label.frame = rect
        label.frame.origin.x += advance / 2 - ink.midX
        if vertical { label.frame.origin.y += ink.midY - (font.ascender + font.descender) / 2 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let label = titleLabel {
            label.frame.origin.y += titleOffsetY
            if centersGlyph, let font = label.font, let text = label.text {
                Self.centerInk(of: label, font: font, text: text, in: bounds, vertical: centersGlyphVertically)
            }
        }
        if let hint = hintLabel, let font = hint.font, let text = hint.text {
            let box = KeyboardViewController.Metrics.self
            Self.centerInk(of: hint, font: font, text: text, in: CGRect(
                x: box.hintBoxLeft, y: 0, width: box.hintBoxSize, height: box.hintBoxSize))
        }
    }
}

class KeyboardViewController: UIInputViewController, UIGestureRecognizerDelegate {

    /// 按键身份。空格的标题会动态变成首选词，所以用 tag 区分按键，不看标题。
    private enum Role: Int {
        case letter          // 字母：进编码
        case insert          // 数字/标点：直接上屏
        case shift
        case backspace
        case space
        case returnKey
        case pageToggle      // 123 / 码
        case secondCandidate // 次选：键面空白，上屏第二个候选
        case dismiss         // 收起键盘：从这个键往下滑触发
        case candidate       // 候选字
    }

    fileprivate enum Metrics {   // fileprivate：KeyButton 也用到角标方格的尺寸
        // ── 基准：iPhone 13 mini 实测（iOS 27.0 与 27.3 同值；375×812pt，截图像素 ÷2.88）──
        // 原生拼音键盘：总高 338 = 候选区 53.4 + 4 行键各 45.1 + 3 个行距 11.2 + 原生底条 70.7。
        // 第三方键盘：系统在自己的 🌐/🎤 底条下方固定留 75pt（比原生底条高 4.3pt）。
        static let keyHeight: CGFloat = 45.1
        // 第三行两端修饰键与字母之间是比 6pt 更宽的 13.5pt
        static let rowGap: CGFloat = 13.5
        static let mainGap: CGFloat = 11.2
        static let keyGap: CGFloat = 6
        // 键区左右边距（原生实测：首键左缘 6.94pt、末键右缘距屏右 6.4pt）
        static let sideMargin: CGFloat = 6.94
        static let sideMarginTrailing: CGFloat = 6.4
        // 原生候选区（面板顶到第一行键顶）；候选文字在这个整区域里垂直居中
        static let candidateBarHeight: CGFloat = 53.4
        // 原生相邻候选字的间距 ≈ 41pt
        static let candidatePitch: CGFloat = 41
        /// 扩展视图高度：原生键盘总高 338 - 系统底条 75
        static let contentHeight: CGFloat = 338 - 75
        /// 底行吃掉剩余高度（比原生矮 4.3pt），前三行保持原生尺寸
        static let bottomRowHeight: CGFloat = contentHeight - candidateBarHeight - keyHeight * 3 - mainGap * 3
        static let modifierWidth: CGFloat = 42        // 123/shift 等两端窄键（原生第三行两端键实测 ≈41.7）
        static let row2Inset: CGFloat = 18      // 原生第二行首键左缘在 25pt
        // 上滑符号角标所在的小方格：紧贴键帽顶边，离左边 3pt
        static let hintBoxLeft: CGFloat = 3
        static let hintBoxSize: CGFloat = 14
    }

    // MARK: - 码表与输入状态

    // 都来自 tiger_index.plist（由 data/build_index.py 从码表预先算好，启动时只读不算）：
    /// 编码 -> 候选字（已按词频降序，连成一个字符串）
    private var table: [String: String] = [:]
    /// 前缀 -> 以它开头的所有编码里的字，按码表词频降序（词频相同按编码字母序）排好
    private var prefixIndex: [String: String] = [:]
    private var code = ""
    private var caret = 0                  // 编码里的光标位置：新字母插在这里（0 = 最前面，code.count = 末尾）
    private var shift = false
    private var capsLock = false               // 双击 shift 进入的大写锁定：打完一个字母也不还原
    private var lastShiftTap: CFTimeInterval = -1
    private var numbersPage = false

    private lazy var haptic = UIImpactFeedbackGenerator(style: .light)
    private var delayTimer: Timer?
    private var repeatTimer: Timer?

    /// 上滑符号：按键字母 -> 直接上屏的符号
    private let symbolByLetter: [String: String] = [
        "q": "1", "w": "2", "e": "3", "r": "4", "t": "5", "y": "6", "u": "7", "i": "8", "o": "9", "p": "0",
        "a": "@", "s": "#", "d": "_", "f": "%", "g": "&", "h": "\"", "j": "'", "k": "(", "l": ")",
        "z": ",", "x": ".", "c": "!", "v": "?", "b": ":", "n": "/", "m": ";",
    ]
    /// 下滑符号：这几个键往下滑输入它们角标符号的全角形式
    private let fullWidthByLetter: [String: String] = [
        "z": "，", "x": "。", "c": "！", "v": "？", "b": "：", "n": "／", "m": "；",
    ]
    private var activeKey: KeyButton?          // 上滑手势开始时按住的字母键
    private var slideTarget: KeyButton?        // 按住 shift/123 滑过去之后，手指下的那个键
    private var slideLeftOriginWasSet = false // 按住 shift/123 的这次触摸是否离开过起点键
    private var tracking = false              // 空格移动光标状态中
    private var spaceHandled = false          // 这次按空格已经用于移动光标，松开时不再上屏
    private var trackX: CGFloat = 0            // 移动光标时已经折算成字符数的横坐标
    private var spaceBrand: UILabel?
    private var pressOrigin: KeyButton?        // 这次触摸最初按下的键（在按键的按下事件里记，不是手势开始的位置）
    private var slideSymbol = false            // 是否已滑入符号模式
    private var slidText = ""                  // 滑入选中的那个符号

    // MARK: - UI

    private let candidateRow = UIStackView()
    private let candidateScroll = UIScrollView()
    private let candidateBarView = UIStackView()
    private let gridStack = UIStackView()
    private var spaceButton: KeyButton?
    private var shiftButton: KeyButton?
    private var pageButton: KeyButton!        // 123 / 符号页的「码」，三页共用
    private var letterRows: [UIView] = []
    private var numberRows: [UIView] = []
    private var bottomRow: UIView?
    private var dismissButton: KeyButton!        // 收起键盘，在候选行左端
    private var codePrefixes: Set<String> = []   // 所有编码的真前缀（判断一个编码后面还能不能续打）
    private var letterButtons: [KeyButton] = []

    override func loadView() {
        // 普通透明 UIView。不用 UIInputView(.keyboard)：系统在扩展视图后面已经画了一层
        // 键盘底板（原生键盘的本体就是它），这里不再叠自己的面板，按键和候选字直接画在底板上。
        view = UIView()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 键盘窗口上有系统手势的"闸门"，会扣住触摸开始事件，贴边的按键会丢掉"按下"。
        // 让它们不再延迟触摸，按键就能照常收到按下事件。
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        loadTable()
        buildUI()
        // 高度只做一次固定声明（≤999 优先级，系统按字面采纳），不做任何按状态/机型的适配。
        // 系统另加的高度：首次呈现 75pt，切回 App 后 92pt（顶部多一条 17pt 空白背板），
        // 所以键盘总高是 338 / 355。两态请求不同高度会带来肉眼可见的弹出跳变，所以不处理。
        let heightConstraint = view.heightAnchor.constraint(equalToConstant: Metrics.contentHeight)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        setShift(false)
        refreshCandidates()
    }

    // MARK: - 码表

    private func loadTable() {
        // 扩展里 Bundle.main 指向宿主 App，必须用 Bundle(for:) 才能拿到扩展自己包里的资源
        let bundle = Bundle(for: Self.self)
        guard let url = bundle.url(forResource: "tiger_index", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let codes = root["codes"] as? [String: String] else {
            return
        }
        table = codes
        prefixIndex = root["prefix"] as? [String: String] ?? [:]
        // 唯一码判断：这个编码是别的编码的前缀，就还能续打
        codePrefixes = Set(prefixIndex.keys)
    }

    private static let candidateFont = UIFont.systemFont(ofSize: 19.5, weight: .regular)   // 原生候选字号
    // MARK: - 布局

    private func buildUI() {
        buildCandidateBar()

        // ── 字母页三行 ──
        let r1 = keyRow("qwertyuiop".map(String.init))
        let r2 = insetRow(keyRow("asdfghjkl".map(String.init)))
        let mid = keyRow("zxcvbnm".map(String.init))
        let shiftB = makeKey(symbol: "shift", role: .shift)
        shiftB.widthAnchor.constraint(equalToConstant: Metrics.modifierWidth).isActive = true
        // 第三行右端的占位，123 按钮摆在它的位置上
        let slot3 = spacer(Metrics.modifierWidth)
        // 123 不放进这一行里：按下它的瞬间页面就换了，这一行会被隐藏，落在隐藏视图上的触摸会被系统取消，
        // 就没法继续滑到数字键上。所以它是一个常驻按钮，三页共用，摆在行尾占位视图的位置上
        //（位置绑在底行上，见下方约束：字母页第三行和符号页第三行在隐藏时高度都会塌成 0，不能绑它们）
        let r3 = hStack([shiftB, mid, slot3], spacing: Metrics.rowGap)
        shiftButton = shiftB
        letterRows = [r1, r2, r3]
        pageButton = makeKey(title: "123", role: .pageToggle, font: 17.5)

        // ── 123 符号页三行：前两排 20 个符号，第三排 6 个全角引号，右端是常驻的「码」 ──
        // centers 里的符号按墨迹上下左右都居中（其余符号上下用系统的排法）
        let n1 = keyRow(["$", "~", "`", "|", "—", "\\", "[", "]", "{", "}"], role: .insert, font: 22,
                        centers: ["~", "—", "|", "[", "]", "{", "}"])
        // 《 》 用苹方并按墨迹居中（全角字形在方框里偏着），其余用系统字体
        let n2 = hStack(
            keyRow(["+", "-", "*", "×", "·", "^"], role: .insert, font: 22, centers: ["+", "-", "*", "×", "·"]).arrangedSubviews
                + ["《", "》", "<", ">"].map {
                    makeKey(title: $0, role: .insert, font: 22, cjkFont: $0 == "《" || $0 == "》", centers: $0 == "<" || $0 == ">")
                },
            spacing: Metrics.keyGap)
        n2.distribution = .fillEqually
        let n3 = hStack([keyRow(["“", "”", "『", "』", "「", "」"], role: .insert, font: 23, cjkFont: true),
                         spacer(Metrics.modifierWidth)], spacing: Metrics.keyGap)
        numberRows = [n1, n2, n3]
        numberRows.forEach { $0.isHidden = true }

        // ── 共用底行：等分三键 [次选(空白键)][空格][⏎]；收起键在候选行左端 ──
        let second = makeKey(role: .secondCandidate)   // 键面空白
        let space = makeKey(role: .space)
        addSpaceBrand(space)
        spaceButton = space
        let ret = makeKey(symbol: "return", role: .returnKey)
        let bottom = UIStackView(arrangedSubviews: [second, space, ret])
        bottom.axis = .horizontal
        bottom.distribution = .fillEqually
        bottom.spacing = Metrics.keyGap
        bottom.heightAnchor.constraint(equalToConstant: Metrics.bottomRowHeight).isActive = true
        bottomRow = bottom

        // ── 纵向排布 ──
        // 每一行都有显式高度：垂直 UIStackView 的 fill 分布会在总高和内容有出入时
        // 悄悄挤压行距，逐像素对齐必须完全可控。符号页整页显隐由 stack 收纳。
        let grid = gridStack
        for row in [candidateBarView, r1, r2, r3, n1, n2, n3, bottom] { grid.addArrangedSubview(row) }
        grid.axis = .vertical
        grid.spacing = Metrics.mainGap
        // 原生候选文字在「面板顶→第一行键顶」的整个候选区里居中，
        // 所以候选栏与第一行键之间不能再叠加一个行距
        grid.setCustomSpacing(0, after: candidateBarView)
        grid.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(grid)
        // 视图高度 = 候选区 + 三行键 + 底行 + 行距，所以键区上下都钉到视图边
        pageButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pageButton)   // 常驻按钮，不在任何一页的行里
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.sideMargin),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.sideMarginTrailing),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pageButton.widthAnchor.constraint(equalToConstant: Metrics.modifierWidth),
            pageButton.heightAnchor.constraint(equalToConstant: Metrics.keyHeight),
            pageButton.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
            pageButton.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -Metrics.mainGap),
        ])

        // ── 收起键盘的键：在候选行左端，和 ⌫ 对称 ──
        dismissButton = makeKey(symbol: "chevron.down", role: .dismiss)
        dismissButton.translatesAutoresizingMaskIntoConstraints = false
        candidateBarView.insertArrangedSubview(dismissButton, at: 0)
        NSLayoutConstraint.activate([
            dismissButton.widthAnchor.constraint(equalToConstant: Metrics.modifierWidth),
            dismissButton.heightAnchor.constraint(equalToConstant: Metrics.keyHeight),
        ])

        // 上滑符号手势：cancelsTouchesInView = false 让按键的 UIControl 事件照常走
        let pan = UIPanGestureRecognizer(target: self, action: #selector(keyPanned(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = self
        view.addGestureRecognizer(pan)

        // 空格移动光标：用系统长按手势的默认触发条件（不自己定时间），同样不打断按键自己的触摸事件
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(spaceHeld(_:)))
        hold.cancelsTouchesInView = false
        hold.delegate = self
        view.addGestureRecognizer(hold)
    }

    /// 候选栏：只放候选字（composing 编码显示在输入区域内），最多 6 个，整排在栏里居中。
    private func buildCandidateBar() {
        candidateRow.axis = .horizontal
        // 每个候选按钮宽 41pt（原生候选间距），按钮之间不再留间距
        candidateRow.spacing = 0
        candidateRow.translatesAutoresizingMaskIntoConstraints = false

        candidateScroll.backgroundColor = .clear
        candidateScroll.showsHorizontalScrollIndicator = false
        candidateScroll.isScrollEnabled = false   // 候选最多 6 个，一排放得下，不需要滑动
        candidateScroll.translatesAutoresizingMaskIntoConstraints = false
        candidateScroll.setContentHuggingPriority(UILayoutPriority(rawValue: 249), for: .horizontal)
        candidateScroll.addSubview(candidateRow)
        // 候选整排在候选区里居中（收起键和 ⌫ 之间）；候选少时也居中
        NSLayoutConstraint.activate([
            candidateRow.centerXAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.centerXAnchor),
            candidateRow.leadingAnchor.constraint(greaterThanOrEqualTo: candidateScroll.contentLayoutGuide.leadingAnchor),
            candidateRow.trailingAnchor.constraint(lessThanOrEqualTo: candidateScroll.contentLayoutGuide.trailingAnchor),
            candidateRow.topAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.topAnchor),
            candidateRow.bottomAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.bottomAnchor),
        ])

        candidateBarView.axis = .horizontal
        // 系统只把触摸送到画了东西的位置，完全透明的地方点不到。候选行里的 ⌫、候选字
        // 都不画键帽，所以由候选栏自己铺一层 1% 的黑（肉眼看不出）把它们垫住。
        candidateBarView.backgroundColor = UIColor(white: 0, alpha: 0.01)
        candidateBarView.alignment = .center   // 子视图各自带高度，在行内垂直居中
        // 收起键、候选、⌫ 之间不留间距：候选两端的边缘就是两个键的边缘
        candidateBarView.spacing = 0
        candidateBarView.addArrangedSubview(candidateScroll)
        candidateBarView.heightAnchor.constraint(equalToConstant: Metrics.candidateBarHeight).isActive = true
        candidateScroll.heightAnchor.constraint(equalToConstant: Metrics.candidateBarHeight).isActive = true

        // ── 删除键放候选行右端：和 123 键一样大（42×45），在行内居中 ──
        let del = makeKey(symbol: "delete.left", role: .backspace)
        del.translatesAutoresizingMaskIntoConstraints = false
        candidateBarView.addArrangedSubview(del)
        NSLayoutConstraint.activate([
            del.widthAnchor.constraint(equalToConstant: Metrics.modifierWidth),
            del.heightAnchor.constraint(equalToConstant: Metrics.keyHeight),
        ])
        candidateBarView.translatesAutoresizingMaskIntoConstraints = false
    }

    /// `centers`：这些键的字按墨迹上下左右都居中（括号、星号、尖括号这类符号，按字形方框居中会偏）
    private func keyRow(_ letters: [String], role: Role = .letter, font: CGFloat = 25,
                        cjkFont: Bool = false, centers: Set<String> = []) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: letters.map {
            makeKey(title: $0, role: role, font: font, cjkFont: cjkFont, centers: centers.contains($0))
        })
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = Metrics.keyGap
        stack.heightAnchor.constraint(equalToConstant: Metrics.keyHeight).isActive = true
        return stack
    }

    private func hStack(_ items: [UIView], spacing: CGFloat) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: items)
        stack.axis = .horizontal
        stack.spacing = spacing
        stack.heightAnchor.constraint(equalToConstant: Metrics.keyHeight).isActive = true
        return stack
    }

    private func insetRow(_ inner: UIView) -> UIStackView {
        let wrap = UIStackView(arrangedSubviews: [spacer(Metrics.row2Inset), inner, spacer(Metrics.row2Inset)])
        wrap.axis = .horizontal
        // 和 keyRow 一样给出高度，否则 grid 的 fill 会把多出来的高度全塞给这一行
        wrap.heightAnchor.constraint(equalToConstant: Metrics.keyHeight).isActive = true
        return wrap
    }

    private func spacer(_ width: CGFloat) -> UIView {
        let view = UIView()
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        return view
    }

    /// 原生键帽字母，参数都是对原生键盘逐键量字形（外框 + 墨量）得来的：
    /// 小写 25pt / 字重 -0.2；大写 21.5pt / 字重轴 445（原生大写比小写小一号，但笔画更实）；
    /// 两者都用 width 轴 95%
    private static func letterFont(size: CGFloat, weight: UIFont.Weight = UIFont.Weight(rawValue: -0.2),
                                   wght: Float? = nil) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        var axes: [NSNumber: NSNumber] = [NSNumber(value: 0x77647468): NSNumber(value: Float(95))]
        if let wght { axes[NSNumber(value: 0x77676874)] = NSNumber(value: wght) }   // 字重轴，直接指定
        let descriptor = base.fontDescriptor.addingAttributes([
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes,
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    // MARK: - 按键外观

    /// 键帽底色（随深浅模式变化）。所有给键帽上底色的地方都必须走 restingColor，
    /// 不能各写各的，否则深色模式下会被刷成别的颜色。
    private static let keycapColor = UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(white: 0.28, alpha: 1) : .white
    }

    /// 松开时的键帽底色：候选行里的键（收起键、⌫、候选字）不画键帽；
    /// 回车和大写锁定是灰；其余是键帽底色
    private func restingColor(_ key: UIButton) -> UIColor {
        switch Role(rawValue: key.tag) {
        case .backspace, .dismiss, .candidate: .clear
        case .returnKey: .secondarySystemFill
        case .shift where shift: .secondarySystemFill
        default: Self.keycapColor
        }
    }

    /// 按下时的键帽底色。候选行里的键和候选文字一样，按下也不亮
    private func pressedColor(_ key: UIButton) -> UIColor {
        switch Role(rawValue: key.tag) {
        case .backspace, .dismiss, .candidate: .clear
        default: .tertiarySystemFill
        }
    }

    private func makeKey(title: String? = nil, symbol: String? = nil, role: Role, font: CGFloat = 24,
                         cjkFont: Bool = false, centers: Bool = false) -> KeyButton {
        let button = KeyButton(type: .custom)   // .system 自带标题/图片切换的淡入淡出
        if let symbol {
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.setPreferredSymbolConfiguration(
                UIImage.SymbolConfiguration(pointSize: 19, weight: .regular), forImageIn: .normal)
        } else if let title {
            button.setTitle(title, for: .normal)
            if role == .letter {
                button.titleLabel?.font = Self.letterFont(size: 25)
                button.titleOffsetY = -1
            } else {
                if cjkFont, let pingFang = UIFont(name: "PingFangSC-Regular", size: font) {
                    button.titleLabel?.font = pingFang
                    button.titleLabel?.textAlignment = .center
                    button.centersGlyph = true
                } else {
                    button.titleLabel?.font = .systemFont(ofSize: font, weight: font >= 22 ? .regular : .medium)
                    if centers {
                        button.titleLabel?.textAlignment = .center
                        button.centersGlyph = true
                        button.centersGlyphVertically = true
                    }
                }
            }
        }
        button.tintColor = .label
        button.setTitleColor(.label, for: .normal)
        // 原生键帽圆角 ≈ 8pt，continuous 曲率，无投影
        button.layer.cornerRadius = 8
        button.layer.cornerCurve = .continuous
        button.tag = role.rawValue
        button.backgroundColor = restingColor(button)   // 在打完标签之后，才知道该上哪种色
        button.addTarget(self, action: #selector(keyTouchDown(_:)), for: .touchDown)
        button.addTarget(self, action: #selector(keyReleased(_:)), for: .touchUpInside)
        button.addTarget(self, action: #selector(keyDraggedOut(_:)), for: .touchDragExit)
        button.addTarget(self, action: #selector(keyOutsideUp(_:)), for: .touchUpOutside)
        button.addTarget(self, action: #selector(keyCancelled(_:)), for: .touchCancel)
        if role == .letter {
            button.letter = title ?? ""
            letterButtons.append(button)
            if let symbol = symbolByLetter[button.letter] { addHint(button, symbol) }
        }
        return button
    }

    /// 空格右下角的“虎”字标（原生拼音这里是“拼”）
    private func addSpaceBrand(_ button: UIButton) {
        let label = UILabel()
        label.text = "虎"
        label.font = .systemFont(ofSize: 11)
        label.textColor = .tertiaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(label)
        NSLayoutConstraint.activate([
            label.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -8),
            label.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -3),
        ])
        spaceBrand = label
    }

    /// 上滑符号角标：放左上角的小方格里并居中。不能放到整键垂直中心——会压到 w/m/a/g 的字母。
    private func addHint(_ button: KeyButton, _ symbol: String) {
        let label = UILabel()
        label.text = symbol
        label.font = .systemFont(ofSize: 8.5, weight: .bold)
        label.textColor = .secondaryLabel
        button.addSubview(label)
        // 位置在 KeyButton.layoutSubviews 里定：按墨迹居中在键帽左上角的小方格里
        button.hintLabel = label
    }

    // MARK: - 触控

    @objc private func keyTouchDown(_ sender: KeyButton) {
        haptic.impactOccurred()
        AudioServicesPlaySystemSound(1104)   // 系统键盘的按键音
        activeKey = sender.tag == Role.letter.rawValue ? sender : nil
        pressOrigin = sender
        slideLeftOriginWasSet = false
        slideSymbol = false
        spaceHandled = false
        sender.backgroundColor = pressedColor(sender)
        // shift、123 按下就生效（不等松开），这样才能按住它滑到目标键上再松开
        if sender.tag == Role.shift.rawValue {
            // 单击：切一次性大写；双击（0.3 秒内再点一次）：大写锁定，和原生一样。长按本身没有额外含义，只用来滑选
            let now = CACurrentMediaTime()
            if now - lastShiftTap < 0.3 {
                capsLock = true
                setShift(true)
            } else {
                capsLock = false
                setShift(!shift)
            }
            lastShiftTap = now
        }
        if sender.tag == Role.pageToggle.rawValue { keyTapped(sender) }
        if sender.tag == Role.backspace.rawValue {
            deleteOnce()
            delayTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    self?.deleteOnce()
                }
            }
        }
    }

    @objc private func keyReleased(_ sender: KeyButton) {
        release(sender)
        endTouch(sender)
    }

    @objc private func keyOutsideUp(_ sender: KeyButton) {
        // 上滑进入符号模式后，手指在键外抬起也照常输入符号
        release(sender)
        endTouch(sender)
    }

    /// 手指抬起时做的事。按下时已经生效过的 shift/123 不再做任何事（从它们滑到别的键由 keyPanned 处理）；
    /// 空格如果是在滑动光标，也不上屏
    private func release(_ sender: KeyButton) {
        if slideSymbol, sender === activeKey {
            insertSlideSymbol(sender)
        } else if sender.tag != Role.backspace.rawValue, sender.tag != Role.shift.rawValue,
                  sender.tag != Role.pageToggle.rawValue,
                  sender.tag != Role.space.rawValue || !spaceHandled {
            keyTapped(sender)
        }
    }

    @objc private func keyDraggedOut(_ sender: KeyButton) {
        // 符号模式下保留预览态等手指抬起；普通滑出仅取消按压
        if !slideSymbol { sender.backgroundColor = restingColor(sender) }
        stopRepeat()
    }

    @objc private func keyCancelled(_ sender: KeyButton) {
        endTouch(sender)
    }

    private func endTouch(_ sender: KeyButton) {
        slideSymbol = false
        if activeKey === sender { activeKey = nil }
        sender.backgroundColor = restingColor(sender)
        if sender.tag == Role.letter.rawValue {
            // 符号预览结束后把键面还原成字母
            sender.setTitle(letterTitle(sender), for: .normal)
            sender.setTitleColor(.label, for: .normal)
            sender.hintLabel?.isHidden = false
        }
        stopRepeat()
    }

    private func stopRepeat() {
        delayTimer?.invalidate()
        delayTimer = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    // MARK: - 上滑符号

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    @objc private func keyPanned(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .changed || gesture.state == .ended else { return }
        if tracking { return }   // 移动光标状态中，按键都不响应
        let location = gesture.location(in: view)
        // 从收起键往下滑：滑出键底 20pt 就收起键盘（和字母键上滑输符号是同一个距离）。
        // 只认从收起键按下的那次触摸；触发后键盘就被系统收走了
        if let origin = pressOrigin, origin === dismissButton, gesture.state == .changed {
            let frame = view.convert(dismissButton.bounds, from: dismissButton)
            if location.y > frame.maxY + 20 { dismissKeyboard() }
            return
        }
        // 按住 shift/123 滑动：手指落在哪个字符键上，松开时就输入那个键；滑回起点键等于取消。
        // 按下 123 的瞬间页面就换了，原来的按钮已经隐藏，所以整个过程只靠手势自己记，不看按钮的触摸事件
        // 手势要等手指移过约 10pt 才开始，所以起点不能用手指此刻的位置：滑得快时手指早已离开起点键。
        // 起点取按下事件里记下的那个键
        if let origin = pressOrigin, origin.tag == Role.shift.rawValue || origin.tag == Role.pageToggle.rawValue {
            // 只有能打出字符的键（字母、数字、标点）可以被滑选；底行、顶栏、「符」都不算，滑到它们上面等于滑到空白
            let under = keyUnder(location).flatMap {
                $0.tag == Role.letter.rawValue || $0.tag == Role.insert.rawValue ? $0 : nil
            }
            if gesture.state == .ended {
                slideTarget?.backgroundColor = restingColor(slideTarget!)
                slideTarget = nil
                // 松手时手指在别的键上：输入那个键（快速一划可能中途没有经过 .changed，这里按松手位置再找一次）
                if let target = under, target !== origin {
                    keyTapped(target)
                } else if under == nil, slideLeftOriginWasSet {
                    // 滑出过起点键、松手时不在任何键上：取消这次按下（shift 熄灭 / 回到字母页）。
                    // 双击锁定的大写不受影响
                    if origin.tag == Role.shift.rawValue {
                        if !capsLock { setShift(false) }
                    } else {
                        numbersPage = false
                        showNumberPage(false)
                    }
                }
                return
            }
            if under !== origin { slideLeftOriginWasSet = true }
            let target = under === origin ? nil : under
            if target !== slideTarget {
                slideTarget?.backgroundColor = restingColor(slideTarget!)
                slideTarget = target
                slideTarget?.backgroundColor = pressedColor(slideTarget!)
            }
            return
        }
        guard gesture.state == .changed, let key = activeKey else { return }
        let frame = view.convert(key.bounds, from: key)
        // 上滑输入角标符号；第三行那六个键往下滑输入对应的全角符号
        let symbol: String? = location.y < frame.minY - 20 ? symbolByLetter[key.letter]
            : location.y > frame.maxY + 20 ? fullWidthByLetter[key.letter] : nil
        // 滑回键内、或换成了另一个符号（上滑改下滑）：先还原成字母
        if slideSymbol, symbol != slidText { restoreLetter(key) }
        if !slideSymbol, let symbol {
            // 滑过键顶/键底 20pt：进入符号模式，键面变蓝预览符号
            slideSymbol = true
            slidText = symbol
            key.setTitle(symbol, for: .normal)
            key.setTitleColor(.white, for: .normal)
            key.backgroundColor = .systemBlue
            key.hintLabel?.isHidden = true   // 键面已经在显示这个符号，角标就重复了
        }
    }

    /// 退出符号预览，键面还原成字母
    private func restoreLetter(_ key: KeyButton) {
        slideSymbol = false
        key.setTitle(letterTitle(key), for: .normal)
        key.setTitleColor(.label, for: .normal)
        key.backgroundColor = pressedColor(key)
        key.hintLabel?.isHidden = false
    }

    /// 屏幕上某个点所在的键（不在键上返回 nil）
    private func keyUnder(_ point: CGPoint) -> KeyButton? {
        var found = view.hitTest(point, with: nil)
        while let current = found, !(current is KeyButton) { found = current.superview }
        return found as? KeyButton
    }

    /// 按住空格不放：进入移动光标状态，左右滑动移动光标，松手恢复。键面保持显示。
    /// 编码中时移动的是编码里的光标（之后打的字母插在这个位置）；没有编码时移动输入框里的光标
    @objc private func spaceHeld(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard pressOrigin === spaceButton else { return }
            haptic.impactOccurred()   // 进入移动光标状态时震一下（原生也有这一下）
            tracking = true
            spaceHandled = true
            trackX = gesture.location(in: view).x
        case .changed:
            guard tracking else { return }
            let point = gesture.location(in: view)
            // 只左右：每 12pt 移一个字，以进入状态时的手指位置为起点。键盘下面就是系统底栏，
            // 没有上下滑动的空间，所以不做上下
            let steps = Int((point.x - trackX) / 12)
            if code.isEmpty {
                guard steps != 0 else { return }
                trackX += CGFloat(steps) * 12
                textDocumentProxy.adjustTextPosition(byCharacterOffset: steps)
            } else {
                // 只在编码范围内左右移动；撞到两头后，多滑过的距离不算，回头时立刻响应
                let moved = max(-caret, min(steps, code.count - caret))
                trackX += CGFloat(moved) * 12
                guard moved != 0 else { return }
                caret += moved
                refreshCandidates()
            }
        case .ended, .cancelled, .failed:
            guard tracking else { return }
            tracking = false
        default:
            break
        }
    }

    private func letterTitle(_ key: KeyButton) -> String {
        shift ? key.letter.uppercased() : key.letter
    }

    private func insertSlideSymbol(_ key: KeyButton) {
        // 编码中滑动输入符号：先原样上屏编码，再上符号
        if !code.isEmpty {
            commitText(code)
            code = ""
            caret = 0
        }
        textDocumentProxy.insertText(slidText)
        refreshCandidates()
    }

    // MARK: - 输入逻辑

    private func keyTapped(_ sender: KeyButton) {
        switch Role(rawValue: sender.tag) {
        case .letter:
            // 满四码再来新字母：先顶上首选（无命中则原样上屏），再开新编码
            if code.count >= 4 {
                commitText(table[code]?.first.map(String.init) ?? code)
                code = ""
                caret = 0
            }
            let letter = shift ? sender.letter.uppercased() : sender.letter
            code.insert(contentsOf: letter, at: code.index(code.startIndex, offsetBy: caret))
            caret += 1
            if shift, !capsLock { setShift(false) }
            // 唯一码：这个编码只有一个字，也没有更长的编码以它开头，不用等四码，直接上屏
            if code.count >= 2, table[code]?.count == 1, !codePrefixes.contains(code) {
                commitText(table[code]!)
                code = ""
                caret = 0
            }
            // 四码命中首选，直接顶屏
            if code.count == 4, let hit = table[code]?.first {
                commitText(String(hit))
                code = ""
                caret = 0
            }
        case .insert:
            // 编码中标点：先原样上屏编码再上符号
            if !code.isEmpty { commitText(code) }
            textDocumentProxy.insertText(sender.title(for: .normal) ?? "")
            code = ""
            caret = 0
            leaveNumberPage()
        case .shift:
            break   // 在按下时处理（keyTouchDown）
        case .space:
            // 有编码：上屏首选；没有编码：输入空格
            if let first = candidates().first {
                commitText(first)
            } else {
                textDocumentProxy.insertText(" ")
            }
            code = ""
            caret = 0
        case .secondCandidate:
            // 没有第二个候选时什么都不做
            if let second = candidates().dropFirst().first {
                commitText(second)
                code = ""
                caret = 0
            }
        case .returnKey:
            if code.isEmpty {
                textDocumentProxy.insertText("\n")
            } else {
                // 正在编码时回车 = 原样上屏编码
                commitText(code)
                code = ""
                caret = 0
            }
        case .pageToggle:
            numbersPage.toggle()
            showNumberPage(numbersPage)
        case .candidate:
            commitText(sender.title(for: .normal) ?? "")
            code = ""
            caret = 0
        case .dismiss:
            break   // 收起靠从这个键往下滑触发（见 keyPanned），点一下不做任何事
        case .backspace, nil:
            break   // 退格在按下时就处理，不走点击
        }
        refreshCandidates()
    }

    /// 显示 123 符号页或回到字母页
    private func showNumberPage(_ show: Bool) {
        letterRows.forEach { $0.isHidden = show }
        numberRows.forEach { $0.isHidden = !show }
        pageButton.setTitle(show ? "码" : "123", for: .normal)
        pageButton.backgroundColor = restingColor(pageButton)
    }

    /// 符号页输入一键后回到字母页
    private func leaveNumberPage() {
        numbersPage = false
        showNumberPage(false)
    }

    /// 候选栏最多显示几个字
    private static let candidateLimit = 6

    /// 候选：编码正好等于输入的字在前，随后是以输入开头的其他编码里的字，按码表词频降序；总共最多 6 个
    private func candidates() -> [String] {
        guard !code.isEmpty else { return [] }
        var result = (table[code] ?? "").map(String.init)
        var seen = Set(result)
        for char in (prefixIndex[code] ?? "").map(String.init) where result.count < Self.candidateLimit {
            if seen.insert(char).inserted {
                result.append(char)
            }
        }
        return result
    }

    /// 上屏：先清掉输入区域里的标记文本（composing 编码），再插入正式文本
    private func commitText(_ text: String) {
        textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        textDocumentProxy.insertText(text)
    }

    private func setShift(_ on: Bool) {
        shift = on
        // 直接切换，不要任何过渡动画：整个更新包在 performWithoutAnimation 里，
        // 结束后再清掉标题层上可能残留的动画
        UIView.performWithoutAnimation {
            if let shiftButton {
                shiftButton.backgroundColor = restingColor(shiftButton)
                shiftButton.setImage(UIImage(systemName: on ? "shift.fill" : "shift"), for: .normal)
            }
            for button in letterButtons {
                button.setTitle(letterTitle(button), for: .normal)
                button.titleLabel?.font = on ? Self.letterFont(size: 21.5, weight: .regular, wght: 445) : Self.letterFont(size: 25)
                // 小写比 UIButton 居中位置高 1pt、大写正好居中（均对原生逐键实测）
                button.titleOffsetY = on ? 0 : -1
                button.setNeedsLayout()
            }
            view.layoutIfNeeded()
        }
        for button in letterButtons { button.titleLabel?.layer.removeAllAnimations() }
    }

    private func deleteOnce() {
        if code.isEmpty {
            textDocumentProxy.deleteBackward()
        } else {
            // 光标在编码最前面时没有字符可删，不动
            if caret > 0 {
                code.remove(at: code.index(code.startIndex, offsetBy: caret - 1))
                caret -= 1
            }
            refreshCandidates()
        }
    }

    /// 刷新候选栏：没有编码时候选栏是空的；编码中显示查表候选，整排居中。
    /// 候选是和其它键同样写法的按钮：每个宽 41pt（原生候选间距），字在按钮里居中，
    /// 所以可点范围是以字为中心、左右各约 10pt 的一块，前后两个字之间没有空隙。
    private func refreshCandidates() {
        let list = candidates()
        candidateRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for candidate in list.prefix(Self.candidateLimit) {
            let button = makeKey(title: candidate, role: .candidate)
            button.titleLabel?.font = Self.candidateFont
            button.titleLabel?.textAlignment = .center
            button.centersGlyph = true   // 字按墨迹在格子里左右居中（只按字形方框居中会偏）
            button.widthAnchor.constraint(equalToConstant: Metrics.candidatePitch).isActive = true
            candidateRow.addArrangedSubview(button)
        }

        // composing 编码以标记文本嵌在输入区域内（下划线样式，系统输入法同款）
        if code.isEmpty {
            textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        } else {
            textDocumentProxy.setMarkedText(code, selectedRange: NSRange(location: caret, length: 0))
        }
    }
}
