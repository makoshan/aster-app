import SwiftUI
import UIKit

/// 手动记一条当下的感受。
///
/// 存在的理由写在 `MoodCheckIn` 的注释里：HRV 和静息心率只测得到身体负荷。
/// 这张表单是那半张拼图的唯一来源，所以它必须能在几秒内记完——除了滑杆，
/// 其它一切都是可选的，滑杆本身也带着默认值，打开就能直接保存。
struct MoodCheckInSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var score: Double
    @State private var factors: Set<MoodFactor> = []
    @State private var note = ""
    /// 备注是最后一栏，键盘弹起来会盖住脚注和一部分标签。没有一个明确的
    /// 收起入口时，用户只能靠猜——「点不动、也输不进去」多半就是这一步卡住。
    @FocusState private var isNoteFocused: Bool

    private let recordedAt: Date

    init(recordedAt: Date = Date(), initialValence: MoodValence = .neutral) {
        self.recordedAt = recordedAt
        _score = State(initialValue: Double(initialValence.rawValue))
    }

    private var valence: MoodValence {
        MoodValence(closestTo: score)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    prompt
                    face
                    scale
                    factorPicker
                    noteField
                    footnote
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .background(Color.pulseSoft)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L("mood.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("mood.cancel")) { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("mood.done")) { isNoteFocused = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("mood.save")) {
                        let saved = store.addMoodCheckIn(
                            valence: valence,
                            factors: MoodFactor.allCases.filter(factors.contains),
                            note: note,
                            at: recordedAt
                        )
                        if saved { dismiss() }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var prompt: some View {
        VStack(spacing: 5) {
            Text(L("mood.prompt"))
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            Label(
                recordedAt.pulseFormatted(date: .abbreviated, time: .shortened),
                systemImage: "clock"
            )
            .font(.caption)
            .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity)
    }

    private var face: some View {
        MoodFaceIcon(valence: valence, tint: tint)
            .frame(height: 132)
            .animation(.snappy(duration: 0.22), value: valence)
            .accessibilityHidden(true)
    }

    private var scale: some View {
        VStack(spacing: 10) {
            Text(valence.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(tint)
                .contentTransition(.identity)

            Slider(value: $score, in: -2...2, step: 1) {
                Text(L("mood.sliderLabel"))
            } minimumValueLabel: {
                Text(MoodValence.lowestTitle)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            } maximumValueLabel: {
                Text(MoodValence.highestTitle)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            }
            .tint(tint)
            .accessibilityValue(valence.title)
        }
        .padding(18)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20).stroke(Color.pulseLine)
        }
    }

    private var factorPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("mood.factorsLabel"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            // 不强制归因：为了过这一关随手点的标签，之后只会污染对照分析。
            FlowChips(items: MoodFactor.allCases) { factor in
                Button {
                    if factors.contains(factor) {
                        factors.remove(factor)
                    } else {
                        factors.insert(factor)
                    }
                } label: {
                    Label(factor.title, systemImage: factor.systemImage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            factors.contains(factor)
                                ? Color.pulseBlueSoft
                                : Color.pulseSurface,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().stroke(
                                factors.contains(factor)
                                    ? Color.pulseBlueDark
                                    : Color.pulseLine
                            )
                        }
                        .foregroundStyle(
                            factors.contains(factor)
                                ? Color.pulseBlueDark
                                : Color.pulseMuted
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(
                    factors.contains(factor) ? .isSelected : []
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("mood.noteLabel"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            TextField(L("mood.notePlaceholder"), text: $note, axis: .vertical)
                .focused($isNoteFocused)
                .lineLimit(2...4)
                .font(.callout)
                .padding(12)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14).stroke(Color.pulseLine)
                }
                .onChange(of: note) { _, newValue in
                    if newValue.count > MoodCheckIn.noteCharacterLimit {
                        note = String(
                            newValue.prefix(MoodCheckIn.noteCharacterLimit)
                        )
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footnote: some View {
        Text(L("mood.footnote"))
            .font(.caption2)
            .foregroundStyle(Color.pulseMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tint: Color { MoodPalette.tint(for: valence) }
}

/// 档位配色。首页卡和打卡表单共用，两处颜色不一致会让人以为记错了。
enum MoodPalette {
    static func tint(for valence: MoodValence) -> Color {
        switch valence {
        case .veryUnpleasant: .pulseCoralDark
        case .unpleasant: .pulseAmberDark
        case .neutral: .pulseBlueDark
        case .pleasant: .pulseMintDark
        case .veryPleasant: .pulseMintDark
        }
    }

    /// 天气隐喻，不用人脸：五张脸很难画得既区分得开又不显得在评判人。
    static func symbol(for valence: MoodValence) -> String {
        switch valence {
        case .veryUnpleasant: "cloud.bolt.rain.fill"
        case .unpleasant: "cloud.fill"
        case .neutral: "cloud.sun.fill"
        case .pleasant: "sun.max.fill"
        case .veryPleasant: "sparkles"
        }
    }

    /// 海星的对应姿势，按表情从蔫到精神排成单调的一列——滑杆往右拉，
    /// 表情只能变好，中间不能出现一张比两边都难过的脸。
    /// 资产缺失时 `MoodFaceIcon` 退回上面的符号，和首页 `MascotIcon` 一致。
    static func mascotAsset(for valence: MoodValence) -> String {
        switch valence {
        case .veryUnpleasant: "MascotRest"
        case .unpleasant: "MascotShy"
        case .neutral: "MascotGreet"
        case .pleasant: "MascotHug"
        case .veryPleasant: "MascotPoint"
        }
    }
}

private struct MoodFaceIcon: View {
    let valence: MoodValence
    let tint: Color

    var body: some View {
        let asset = MoodPalette.mascotAsset(for: valence)
        Group {
            if UIImage(named: asset) != nil {
                Image(asset)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: MoodPalette.symbol(for: valence))
                    .font(.system(size: 62, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// 会换行的标签组。`LazyVGrid` 做不到按内容宽度排，固定列数在中文标签
/// 长短不一时会留下大片空隙。
private struct FlowChips<Item: Hashable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                content(item)
            }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, maxWidth: maxWidth)
        let height = rows.reduce(0) { $0 + $1.height } +
            spacing * CGFloat(max(0, rows.count - 1))
        let contentWidth = rows.map(\.width).max() ?? 0
        // 绝不能把 .infinity 报回去。SwiftUI 在某些测量轮次里会提议
        // unspecified 宽度，原来那句 `proposal.width ?? width` 于是返回无限宽；
        // 外层 ScrollView 拿这个值算内容区，画面看着正常，命中测试却整片失效。
        return CGSize(
            width: min(contentWidth, maxWidth),
            height: height
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) {
        let rows = arrange(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let projected = current.indices.isEmpty
                ? size.width
                : current.width + spacing + size.width
            if !current.indices.isEmpty, projected > maxWidth {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty
                ? size.width
                : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }
}
