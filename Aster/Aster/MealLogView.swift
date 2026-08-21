import SwiftUI
import UIKit

struct MealLogView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let launchMode: MealLogLaunchMode
    @State private var showImagePicker = false
    @State private var showManualEvent = false
    @State private var selectedImageSource: UIImagePickerController.SourceType = .photoLibrary
    @State private var selectedMealImages: [UIImage] = []
    @State private var selectedMealItem: MealItem?
    @State private var didHandleLaunchMode = false
    /// 记录页打开的那一刻就是默认用餐时间。照片的 EXIF 时间不作数：
    /// 相册里翻出来的旧图会把这一餐扔到上周去。
    @State private var mealTime = Date()

    init(launchMode: MealLogLaunchMode = .browse) {
        self.launchMode = launchMode
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                MockAccountInlineNotice()
                mealPhoto
                if !selectedMealImages.isEmpty {
                    mealTimeRow
                    providerEstimateButton
                }
                if let message = store.mealAnalysisMessage {
                    Label(
                        message,
                        systemImage: store.isAnalyzingMeal
                            ? "arrow.triangle.2.circlepath"
                            : "photo.badge.checkmark"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 14))
                }
                detectedItems
                if store.state.currentMeal.balanceGap != nil {
                    mealBalanceInsight
                }
                // 这句话讲的是"这一餐吃得晚"，所以它得看用餐时间——过去
                // 是无条件挂着的，中午十二点记一盘饭也照说"较晚用餐"。
                // 有本人证据时不再受"配了云端就藏"约束：当初藏的是那句
                // 人群常识的样板文案，引用用户自己夜里数字的卡不是样板。
                if store.mealTimingEvidence != nil || !store.canEstimateMealWithCloud,
                   !store.state.currentMeal.items.isEmpty,
                   isLateMeal {
                    mealInsight
                }
                timelinePreview
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .background(Color.pulseBackground)
        .navigationTitle(L("meal.navTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .hidesRootTabBar()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(Color.pulseInk)
                }
                .accessibilityLabel(L("meal.back"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("meal.save")) {
                    if store.saveCurrentMeal(at: mealTime) {
                        dismiss()
                    }
                }
                .fontWeight(.semibold)
                .foregroundStyle(
                    store.state.currentMeal.items.isEmpty ||
                        store.isAnalyzingMeal
                        ? Color.pulseMuted
                        : Color.pulseMint
                )
                .disabled(
                    store.state.currentMeal.items.isEmpty ||
                        store.isAnalyzingMeal
                )
            }
        }
        .sheet(isPresented: $showImagePicker) {
            CameraPicker(sourceType: selectedImageSource) { image in
                guard selectedMealImages.count < AIImageAttachment.maximumCount else {
                    return
                }
                selectedMealImages.append(image)
                // 只在第一张之后跑一次设备端识别：它一次只看一张图，
                // 每加一张就重跑会把用户刚改好的清单冲掉。
                guard
                    selectedMealImages.count == 1,
                    let imageData = image.boundedJPEGData()
                else {
                    return
                }
                Task {
                    await store.analyzeMeal(imageData: imageData)
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showManualEvent) {
            ManualEventSheet()
                .environmentObject(store)
        }
        .sheet(item: $selectedMealItem) { item in
            MealItemEditorSheet(item: item)
                .environmentObject(store)
        }
        .task {
            guard launchMode.opensCameraOnAppear, !didHandleLaunchMode else {
                return
            }
            didHandleLaunchMode = true
            await Task.yield()
            openImagePicker(
                UIImagePickerController.isSourceTypeAvailable(.camera)
                    ? .camera
                    : .photoLibrary
            )
        }
    }

    /// 判据用本人的入睡时刻，没有睡眠记录时退回保守阈值——十点睡的人
    /// 和两点睡的人，同一顿十点的饭不是一回事。
    private var isLateMeal: Bool {
        MealTimingInsight.isLateMeal(
            mealTime: mealTime,
            usualBedtime: store.state.healthDetails.sleep.bedtime
        )
    }

    /// 用餐时间是这一餐在时间线上的位置，跟拍照和保存都无关，所以
    /// 给一个能直接改的选择器，而不是事后去时间线里找。
    private var mealTimeRow: some View {
        HStack {
            Label(L("meal.mealTime"), systemImage: "clock")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            Spacer()
            DatePicker(
                L("meal.mealTime"),
                selection: $mealTime,
                in: ...Date(),
                displayedComponents: [.date, .hourAndMinute]
            )
            .labelsHidden()
        }
        .padding(14)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .stroke(Color.pulseLine)
        }
    }

    /// 照片离开这台设备是一件要用户点头的事，所以云端估算是一颗按钮，
    /// 不是选完照片就自动发出去。没配带视觉的模型时干脆不出现。
    @ViewBuilder
    private var providerEstimateButton: some View {
        if store.canEstimateMealWithCloud, !store.isMockAccount {
            Button {
                // 上云的这份单独压到 1024px：视觉模型的图像 token 与像素数
                // 成正比，而判断"这盘是什么、几份"用不着 1600px。同一张图
                // 268KB → 107KB，四张一起也稳稳在请求体上限内。
                // 设备端识别那条路不联网也不花钱，仍用默认分辨率。
                let payload = selectedMealImages.compactMap {
                    $0.boundedJPEGData(maxDimension: 1_024)
                }
                Task { await store.analyzeMealWithProvider(images: payload) }
            } label: {
                Label(
                    L("meal.estimateWithProvider", store.mealCloudProviderLabel),
                    systemImage: "sparkles"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.pulseMint)
            .disabled(store.isAnalyzingMeal)

            Text(L("meal.providerUploadNote", store.mealCloudProviderLabel))
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 有本人历史证据时引用真实数字；不足三晚对照时只陈述"这一餐吃得晚"
    /// 并邀请对照，**不做人群因果断言**。
    ///
    /// 「较晚用餐会影响睡眠」在群体层面证据是混合的：观察性研究支持，
    /// 但限时进食的 RCT 没测出睡眠时长/质量的显著差异（见
    /// docs/research/2026-08-15-dont-die-evidence-audit.md）。证据 mixed 时，
    /// n-of-1 个人对照才是站得住的表达——而这句兜底出现的时机恰恰是
    /// 用户还没有自己的数据、最不该替他下结论的时候。
    private var lateMealInsightText: String {
        guard let evidence = store.mealTimingEvidence else {
            return L("meal.lateMealInsight")
        }
        return L(
            "meal.lateMealEvidence",
            "\(evidence.lateNights + evidence.earlierNights)",
            "\(evidence.lateMedianNightlyLow)",
            "\(evidence.earlierMedianNightlyLow)"
        )
    }

    private var mealPhoto: some View {
        Group {
            if !selectedMealImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(selectedMealImages.enumerated()), id: \.offset) { index, image in
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 235, height: 235)
                                .clipShape(RoundedRectangle(cornerRadius: 17))
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        selectedMealImages.remove(at: index)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Color.pulseInk)
                                            .frame(width: 30, height: 30)
                                            .background(Color.pulseSurface, in: Circle())
                                    }
                                    .padding(8)
                                    .accessibilityLabel(L("meal.removePhoto"))
                                }
                        }
                    }
                }
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(Color.pulseMintDark)
                        .frame(width: 60, height: 60)
                        .background(Color.pulseMintSoft, in: Circle())
                    Text(L("meal.addPhotoTitle"))
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                    HStack(spacing: 10) {
                        Button(L("meal.takePhoto"), systemImage: "camera.fill") {
                            openImagePicker(.camera)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.pulseMint)
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))

                        Button(L("meal.chooseFromLibrary"), systemImage: "photo.on.rectangle") {
                            openImagePicker(.photoLibrary)
                        }
                        .buttonStyle(.bordered)
                        .tint(Color.pulseMintDark)
                    }
                    Text(L("meal.photoConsentNote"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.pulseSoft)
            }
        }
        .frame(height: 235)
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(alignment: .bottomTrailing) {
            if !selectedMealImages.isEmpty,
               selectedMealImages.count < AIImageAttachment.maximumCount {
                Menu {
                    Button(L("meal.takePhoto"), systemImage: "camera.fill") {
                        openImagePicker(.camera)
                    }
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    Button(L("meal.chooseFromLibrary"), systemImage: "photo.on.rectangle") {
                        openImagePicker(.photoLibrary)
                    }
                } label: {
                    Image(systemName: "photo.badge.plus")
                        .font(.headline)
                        .foregroundStyle(Color.pulseMuted)
                        .frame(width: 44, height: 44)
                        .background(Color.pulseSurface, in: Circle())
                        .shadow(color: .black.opacity(0.12), radius: 9, y: 4)
                }
                .padding(12)
                .accessibilityLabel(L("meal.reselectPhoto"))
            }
        }
    }

    private func openImagePicker(_ source: UIImagePickerController.SourceType) {
        guard UIImagePickerController.isSourceTypeAvailable(source) else {
            return
        }
        selectedImageSource = source
        showImagePicker = true
    }

    private var detectedItems: some View {
        VStack(spacing: 8) {
            HStack {
                Text(L("meal.recognitionResults"))
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        store.isEditingMeal.toggle()
                    }
                } label: {
                    Label(
                        store.isEditingMeal ? L("meal.done") : L("meal.edit"),
                        systemImage: store.isEditingMeal ? "checkmark" : "pencil"
                    )
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                    store.state.currentMeal.items.isEmpty
                        ? Color.pulseMuted
                        : Color.pulseMint
                )
                .disabled(store.state.currentMeal.items.isEmpty)
            }

            if store.state.currentMeal.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "fork.knife.circle")
                        .font(.title)
                        .foregroundStyle(Color.pulseMuted)
                    Text(L("meal.noFoodYet"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("meal.noFoodHint"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 15))
                .overlay {
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(Color.pulseLine)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(store.state.currentMeal.items) { item in
                        DetectedMealRow(
                            item: item,
                            isEditing: store.isEditingMeal,
                            editDetails: { selectedMealItem = item },
                            decrease: { store.adjustMealItem(id: item.id, delta: -0.5) },
                            increase: { store.adjustMealItem(id: item.id, delta: 0.5) }
                        )

                        if item.id != store.state.currentMeal.items.last?.id {
                            Divider()
                                .foregroundStyle(Color.pulseLine)
                        }
                    }
                }
                .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 15))
                .overlay {
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(Color.pulseLine)
                }
            }

            Text(L("meal.recognitionDisclaimer"))
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var mealInsight: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(Color.pulseMintDark)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("meal.localInsight"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseMintDark)
                Text(lateMealInsightText)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            Spacer()
        }
        .padding(15)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.pulseMint.opacity(0.3))
        }
    }

    private var mealBalanceInsight: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "leaf.fill")
                .foregroundStyle(Color.pulseMintDark)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("meal.balance.title"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseMintDark)
                Text(mealBalanceText)
                    .font(.subheadline)
                    .foregroundStyle(Color.pulseInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(15)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.pulseMint.opacity(0.3))
        }
    }

    private var mealBalanceText: String {
        guard let gap = store.state.currentMeal.balanceGap else { return "" }
        return L("meal.balance.\(gap.rawValue)")
    }

    private var timelinePreview: some View {
        VStack(spacing: 8) {
            HStack {
                Text(L("meal.todayTimeline"))
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                Button {
                    showManualEvent = true
                } label: {
                    Label(L("meal.add"), systemImage: "plus")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseMint)
            }

            VStack(spacing: 0) {
                ForEach(store.todayTimeline.prefix(4)) { event in
                    TimelineEventRow(event: event, compact: true)
                }
            }
        }
    }
}

private struct DetectedMealRow: View {
    let item: MealItem
    let isEditing: Bool
    let editDetails: () -> Void
    let decrease: () -> Void
    let increase: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(Color.pulseBlueDark)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                if isEditing {
                    Button(action: editDetails) {
                        Label(item.name, systemImage: "pencil.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                }
                Text(L("meal.confidenceEstimate", "\(Int(item.confidence * 100))"))
                    .font(.system(size: 9))
                    .foregroundStyle(Color.pulseMuted)
            }

            Spacer(minLength: 4)

            if isEditing {
                HStack(spacing: 0) {
                    Button(action: decrease) {
                        Image(systemName: "minus")
                            .frame(width: 28, height: 28)
                    }
                    Text(item.portionLabel)
                        .font(.system(size: 9))
                        .frame(minWidth: 48)
                    Button(action: increase) {
                        Image(systemName: "plus")
                            .frame(width: 28, height: 28)
                    }
                }
                .foregroundStyle(Color.pulseMintDark)
                .background(Color.pulseMintSoft, in: Capsule())
            } else {
                Text(item.portionLabel)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMintDark)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.pulseMintSoft, in: Capsule())
            }

            Text("\(item.estimatedCalories) kcal")
                .font(.caption2)
                .foregroundStyle(Color.pulseMintDark)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.pulseMintSoft, in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }

    private var symbol: String {
        if item.name.localizedCaseInsensitiveContains("salmon") || item.name.contains("三文鱼") {
            return "fish"
        }
        if item.name.localizedCaseInsensitiveContains("soup") || item.name.contains("汤") {
            return "takeoutbag.and.cup.and.straw"
        }
        return "cup.and.saucer"
    }
}

private struct MealItemEditorSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let item: MealItem

    @State private var name: String
    @State private var quantity: Double
    @State private var calories: String

    init(item: MealItem) {
        self.item = item
        _name = State(initialValue: item.name)
        _quantity = State(initialValue: item.quantity)
        _calories = State(initialValue: String(item.caloriesPerUnit))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("meal.food")) {
                    TextField(L("meal.foodName"), text: $name)
                    Stepper(
                        L("meal.portionStepper", "\(quantity.formatted(.number.precision(.fractionLength(1))))", "\(item.unit)"),
                        value: $quantity,
                        in: 0.5...10,
                        step: 0.5
                    )
                    TextField(L("meal.caloriesPerServing"), text: $calories)
                        .keyboardType(.numberPad)
                }

                Section {
                    Text(L("meal.editorDisclaimer"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                }
            }
            .navigationTitle(L("meal.correctTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("meal.cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("meal.save")) {
                        guard let caloriesValue = Int(calories) else {
                            return
                        }
                        if store.updateMealItem(
                            id: item.id,
                            name: name,
                            quantity: quantity,
                            caloriesPerUnit: caloriesValue
                        ) {
                            dismiss()
                        }
                    }
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || Int(calories) == nil
                    )
                }
            }
        }
    }
}
