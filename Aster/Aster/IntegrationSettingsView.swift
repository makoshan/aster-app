import AVFoundation
import EventKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ProfileView: View {
    var body: some View {
        IntegrationSettingsView(mode: .profile)
    }
}

struct IntegrationSettingsView: View {
    enum Mode {
        case profile
        case settings
    }

    let mode: Mode
    @EnvironmentObject private var store: AppStore
    @AppStorage("pulse.appearance.darkMode") private var darkModeEnabled = false
    @ObservedObject private var localization = LocalizationManager.shared
    @State private var showDeleteConfirmation = false
    @State private var isDataImporterPresented = false
    @State private var showDeleteICloudConfirmation = false
    @State private var showProfileOptions = false
    @State private var showBasicsEditor = false
    @State private var showBasicsDetail = false
    @State private var showPrivacyDetail = false

    init(mode: Mode = .settings) {
        self.mode = mode
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch mode {
                case .profile:
                    healthAgeSettings
                    personalDataSettings
                    dataSourceSettings
                    statusMessages
                case .settings:
                    wellnessPreferenceSettings
                    appearanceSettings
                    languageSettings
                    aiSettings
                    backendSettings
                    if ReleaseFeaturePolicy.iCloudSyncEnabled {
                        iCloudSyncSettings
                    }
                    reminderSettings
                    privacySettings
                }
            }
            .padding(20)
            // The root tab bar floats over this scroll view on iOS 26; leave
            // enough scrollable tail for the language and integration rows.
            .padding(.bottom, 24)
        }
        .background(Color.pulseBackground)
        .navigationTitle(mode == .profile ? L("tab.profile") : L("settings.nav.title"))
        // Inline keeps the top compact; the large-title area left a tall
        // blank band above the content (worse on iOS 26 hardware).
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(Color.pulseBackground, for: .navigationBar)
        .toolbar {
            if mode == .profile {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        IntegrationSettingsView(mode: .settings)
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                    }
                    .accessibilityLabel(L("profile.settings.open"))
                    .accessibilityHint(L("profile.settings.hint"))
                }
            }
        }
        .sheet(isPresented: $showBasicsEditor) {
            PersonalBasicsSheet()
                .environmentObject(store)
        }
        .alert(L("settings.privacy.delete_all_confirm_title"), isPresented: $showDeleteConfirmation) {
            Button(L("settings.common.cancel"), role: .cancel) {}
            Button(L("settings.privacy.delete_all_confirm_action"), role: .destructive) {
                Task { await store.deleteAllPersonalData() }
            }
        } message: {
            Text(L("settings.privacy.delete_all_message"))
        }
        .alert(L("settings.icloud.delete_confirm_title"), isPresented: $showDeleteICloudConfirmation) {
            Button(L("settings.common.cancel"), role: .cancel) {}
            Button(L("settings.icloud.delete_confirm_action"), role: .destructive) {
                Task { _ = await store.deleteICloudCopy() }
            }
        } message: {
            Text(L("settings.icloud.delete_message"))
        }
    }

    /// 出生日期、身高和体重是用户的数据，不是 App 偏好；留在「我的」。
    private var personalDataSettings: some View {
        personalBasicsSettings
            .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    /// 「主要想改善什么」只改变建议排序，因此属于设置，不占用数据主页首屏。
    private var wellnessPreferenceSettings: some View {
        wellnessProfileSettings
            .padding(16)
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.pulseLine)
            }
    }

    /// 身体年龄和功能年龄的常驻入口。首页那两张卡叉掉之后不会自己回来，
    /// 这里就是唯一还找得到它们的地方——所以叉掉的那张顺带给一个「放回首页」。
    private var healthAgeSettings: some View {
        VStack(spacing: 0) {
            healthAgeRow(
                card: .bodyAge,
                symbol: "figure.mind.and.body",
                title: L("home.bodyAge.title"),
                detail: store.bodyAgeSummary
            ) {
                BodyAgeDetailView()
            }

            Divider().padding(.leading, 54)

            healthAgeRow(
                card: .functionalAge,
                symbol: "figure.strengthtraining.functional",
                title: L("home.functionalAge.title"),
                detail: store.functionalAgeSummary
            ) {
                FunctionalAgeDetailView()
            }
        }
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    private func healthAgeRow<Destination: View>(
        card: AppStore.DismissibleHomeCard,
        symbol: String,
        title: String,
        detail: String,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        HStack(spacing: 0) {
            NavigationLink(destination: destination) {
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.headline)
                        .foregroundStyle(Color.pulseMintDark)
                        .frame(width: 36, height: 36)
                        .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 11))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(Color.pulseMuted)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if store.isHomeCardDismissed(card) {
                Button {
                    store.restoreHomeCard(card)
                } label: {
                    Image(systemName: "pin")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMintDark)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("profile.healthAge.restore", title))
                .padding(.trailing, 4)
            }
        }
    }

    private var appearanceSettings: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.fill")
                .font(.headline)
                .foregroundStyle(Color.pulseBlueDark)
                .frame(width: 36, height: 36)
                .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 11))

            VStack(alignment: .leading, spacing: 3) {
                Text(L("settings.appearance.dark_mode"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Text(L("settings.appearance.dark_mode_detail"))
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            }

            Spacer()

            Toggle(L("settings.appearance.dark_mode"), isOn: $darkModeEnabled)
                .labelsHidden()
        }
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    /// 界面语言。默认跟随系统，但出国常住、或者系统语言和阅读习惯不一致的人
    /// 需要能单独改这一项，所以「跟随系统」是选项之一而不是唯一行为。
    private var languageSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.headline)
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(width: 36, height: 36)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 11))

                VStack(alignment: .leading, spacing: 3) {
                    Text(L("settings.language.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("settings.language.detail"))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                }

                Spacer()
            }

            Picker(
                L("settings.language.title"),
                selection: Binding(
                    get: { localization.override },
                    set: { localization.override = $0 }
                )
            ) {
                Text(L("settings.language.system")).tag(AppLanguage?.none)
                ForEach(AppLanguage.allCases) { language in
                    Text(language.nativeName).tag(AppLanguage?.some(language))
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    private var dataSourceSettings: some View {
        VStack(spacing: 0) {
            NavigationLink {
                CenewBandDetailView(service: store.cenewBandService)
            } label: {
                IntegrationRow(
                    symbol: "watch.analog",
                    title: L("settings.cenew.title"),
                    detail: store.cenewBandDescription,
                    status: store.cenewBandConnection,
                    statusLabel: store.isMockAccount ? L("settings.common.mock_badge") : nil,
                    showsDisclosure: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint(L("settings.integration.row_hint"))
            Divider().padding(.leading, 54)
            NavigationLink {
                GoogleHealthDetailView()
            } label: {
                IntegrationRow(
                    symbol: "waveform.path.ecg.rectangle",
                    title: L("settings.google.title"),
                    detail: store.googleHealthDescription,
                    status: store.googleHealthConnection,
                    statusLabel: store.isMockAccount ? L("settings.common.mock_badge") : nil,
                    showsDisclosure: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint(L("settings.integration.row_hint"))
            Divider().padding(.leading, 54)
            NavigationLink {
                AppleHealthDetailView()
            } label: {
                IntegrationRow(
                    symbol: "heart.text.square",
                    title: L("settings.apple.title"),
                    detail: store.appleHealthOrigins?.includesGoogleHealthSync == true
                        ? L("settings.apple.row_detail_google")
                        : L("settings.apple.row_detail_default"),
                    status: store.healthConnection,
                    statusLabel: store.isMockAccount ? L("settings.common.mock_badge") : nil,
                    showsDisclosure: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint(L("settings.integration.row_hint"))
            Divider().padding(.leading, 54)
            IntegrationRow(
                symbol: "calendar",
                title: L("settings.calendar.title"),
                detail: L("settings.calendar.detail"),
                status: store.calendarConnection,
                statusLabel: store.isMockAccount ? L("settings.common.mock_badge") : nil,
                action: store.isMockAccount ? nil : {
                    if calendarAccessDenied {
                        openSystemSettings()
                    } else {
                        Task { await store.connectCalendar() }
                    }
                }
            )
            Divider().padding(.leading, 54)
            IntegrationRow(
                symbol: "camera",
                title: L("settings.camera.title"),
                detail: L("settings.camera.detail"),
                status: cameraStatus,
                statusLabel: cameraStatusLabel
            )
        }
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    private var aiSettings: some View {
        aiModelRow
            .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.pulseLine)
            }
    }

    private var backendSettings: some View {
        IntegrationRow(
            symbol: "server.rack",
            title: L("settings.backend.title"),
            detail: backendDetail,
            status: store.backendConnection,
            statusLabel: backendStatusLabel,
            action: store.backendConnection == .unavailable
                ? { Task { await store.connectDataSources() } }
                : nil
        )
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    private var aiModelRow: some View {
        NavigationLink {
            AISettingsView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.headline)
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(width: 36, height: 36)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 11))

                VStack(alignment: .leading, spacing: 3) {
                    Text(L("settings.ai.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(L("settings.ai.detail"))
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .lineLimit(2)
                }

                Spacer()

                Text(store.aiProviderConfiguration.kind.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 同步进度、上一次操作的结果和来源监控原本是三只并排的浅色方框，
    /// 讲的都是"刚才发生了什么"，合成一只后页面不再被空方框切碎。
    @ViewBuilder
    private var statusMessages: some View {
        if store.isConnectingHealth
            || store.integrationMessage != nil
            || store.appleHealthSourceMonitorMessage != nil {
            VStack(alignment: .leading, spacing: 10) {
                if store.isConnectingHealth {
                    ProgressView(value: store.dataSyncProgress) {
                        Text(L("settings.status.reading_apple"))
                            .font(.caption)
                    }
                    .tint(Color.pulseMint)
                }

                if let message = store.integrationMessage {
                    Label(message, systemImage: store.integrationMessageSymbol)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let message = store.appleHealthSourceMonitorMessage {
                    if store.isConnectingHealth || store.integrationMessage != nil {
                        Divider()
                    }
                    Label(L("settings.apple.source_monitor"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("settings.apple.source_monitor_note"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 15))
        }
    }

    private var iCloudSyncSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "icloud.and.arrow.up.fill")
                    .font(.title3)
                    .foregroundStyle(Color.pulseBlueDark)
                    .frame(width: 32, height: 32)
                    .background(Color.pulseBlueSoft, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("settings.icloud.title"))
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                    Text(L("settings.icloud.detail"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle(
                    L("settings.icloud.title"),
                    isOn: Binding(
                        get: { store.iCloudSyncEnabled },
                        set: { enabled in
                            Task { await store.setICloudSyncEnabled(enabled) }
                        }
                    )
                )
                .labelsHidden()
                .disabled(
                    store.isMockAccount ||
                    !store.iCloudSyncAvailable ||
                    store.iCloudSyncConnection == .connecting
                )
            }

            if !store.iCloudSyncAvailable, !store.isMockAccount {
                Text(L("settings.icloud.needs_login"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.iCloudSyncEnabled {
                HStack {
                    if store.iCloudSyncConnection == .connecting {
                        ProgressView()
                    } else {
                        Image(systemName: store.iCloudSyncConnection == .connected
                            ? "checkmark.shield.fill"
                            : "exclamationmark.icloud.fill")
                            .foregroundStyle(store.iCloudSyncConnection.tint)
                    }
                    Text(iCloudStatusText)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                    Spacer()
                    Button(L("settings.icloud.sync_now")) {
                        Task { await store.syncICloudNow() }
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(store.iCloudSyncConnection == .connecting)
                }
            }

            if let message = store.iCloudSyncMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.iCloudHasCloudCopy {
                Button(L("settings.icloud.delete_copy"), role: .destructive) {
                    showDeleteICloudConfirmation = true
                }
                .font(.caption.weight(.semibold))
            }
        }
        .padding(PulseDesignSystem.Spacing.lg)
        .background(
            Color.pulseSurface,
            in: RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PulseDesignSystem.Radius.card)
                .stroke(Color.pulseLine)
        }
    }

    private var iCloudStatusText: String {
        if store.iCloudSyncConnection == .connecting {
            return L("settings.icloud.status_syncing")
        }
        if let date = store.iCloudLastSyncedAt {
            return L("settings.icloud.last_synced", date.pulseFormatted(date: .abbreviated, time: .shortened))
        }
        return L("settings.icloud.waiting_first")
    }

    /// 读系统状态而不是 store 里的连接态：用户去设置里放开之后回来，
    /// 这一行要能立刻回到"再申请一次"，而不是继续把人往设置里推。
    private var calendarAccessDenied: Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted:
            true
        default:
            false
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private var cameraStatus: AppStore.ConnectionState {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            .connected
        case .denied, .restricted:
            .unavailable
        case .notDetermined:
            .notRequested
        @unknown default:
            .unavailable
        }
    }

    // 状态词汇统一按"用户现在需要做什么"来写，并且每个词自解释：
    // 不再让「已配置」和「服务正常」这种差别靠猜。
    private var cameraStatusLabel: String {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            L("settings.status.authorized")
        case .denied:
            L("settings.camera.status_denied")
        case .restricted:
            L("settings.camera.status_restricted")
        case .notDetermined:
            // 与 iOS 系统设置里的说法保持一致。
            L("settings.camera.status_ask")
        @unknown default:
            L("settings.status.unavailable")
        }
    }

    /// 连不上时先说清「你会少掉什么」和「什么不受影响」，再谈重试。
    private var backendDetail: String {
        switch store.backendConnection {
        case .unavailable:
            L("settings.backend.detail_unavailable")
        case .notRequested:
            L("settings.backend.detail_not_requested")
        default:
            L("settings.backend.detail_default")
        }
    }

    private var backendStatusLabel: String {
        switch store.backendConnection {
        case .notRequested:
            L("settings.backend.status_not_configured")
        case .connecting:
            L("settings.backend.status_checking")
        case .configured:
            // 地址填好了，但还没成功取回过一次建议。
            L("settings.backend.status_configured")
        case .authorizationRequired:
            L("settings.backend.status_needs_action")
        case .connected:
            L("settings.backend.status_ok")
        case .unavailable:
            L("settings.backend.status_failed")
        }
    }

    private var reminderSettings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(L("settings.reminders.title"), systemImage: "bell.badge")
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                Text(L("settings.reminders.local_badge"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            }
            .padding(16)

            Divider().padding(.leading, 16)

            ReminderToggleRow(
                symbol: "bolt.heart.fill",
                color: .pulseCoral,
                title: L("settings.reminders.stress_title"),
                detail: L("settings.reminders.stress_detail"),
                isOn: reminderBinding(for: .stress),
                isUpdating: store.reminderUpdating == .stress
            )

            Divider().padding(.leading, 58)

            ReminderToggleRow(
                symbol: "drop.fill",
                color: .pulseBlue,
                title: L("settings.reminders.hydration_title"),
                detail: L("settings.reminders.hydration_detail"),
                isOn: reminderBinding(for: .hydration),
                isUpdating: store.reminderUpdating == .hydration
            )

            Divider().padding(.leading, 58)

            ReminderToggleRow(
                symbol: "figure.walk",
                color: .pulseAmber,
                title: L("settings.reminders.sedentary_title"),
                detail: L("settings.reminders.sedentary_detail"),
                isOn: reminderBinding(for: .sedentary),
                isUpdating: store.reminderUpdating == .sedentary
            )

            Divider().padding(.leading, 58)

            ReminderToggleRow(
                symbol: "moon.stars.fill",
                color: .pulseBlueDark,
                title: L("settings.reminders.evening_title"),
                detail: L("settings.reminders.evening_detail"),
                isOn: reminderBinding(for: .eveningRoutine),
                isUpdating: store.reminderUpdating == .eveningRoutine
            )

            // 时间选择只在开关打开后出现：关着时它什么都不排程，
            // 摆一个无效的选择器等于暗示它在生效。
            if store.eveningRoutineRemindersEnabled {
                DatePicker(
                    L("settings.reminders.bedtime"),
                    selection: preferredBedtimeBinding,
                    displayedComponents: .hourAndMinute
                )
                .datePickerStyle(.compact)
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }

            Divider().padding(.leading, 58)

            ReminderToggleRow(
                symbol: "heart.text.square.fill",
                color: .pulseMintDark,
                title: L("settings.reminders.health_nudge_title"),
                detail: L("settings.reminders.health_nudge_detail"),
                isOn: reminderBinding(for: .healthNudge),
                isUpdating: store.reminderUpdating == .healthNudge
            )

            Divider().padding(.leading, 58)

            nightlyBandRow

            CollapsibleNote(
                title: L("settings.reminders.note_title"),
                text: L("settings.reminders.note_text")
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            if let message = store.reminderMessage {
                Label(
                    message,
                    systemImage: store.reminderPermissionDenied
                        ? "exclamationmark.bell"
                        : "checkmark.circle"
                )
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .padding(.horizontal, 16)
                .padding(.bottom, store.reminderPermissionDenied ? 8 : 14)
            }

            if store.reminderPermissionDenied {
                Button(L("settings.reminders.open_notification_settings")) {
                    guard
                        let url = URL(
                            string: UIApplication.openNotificationSettingsURLString
                        )
                    else {
                        return
                    }
                    UIApplication.shared.open(url)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseBlueDark)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.pulseLine)
        }
    }

    /// Six paragraphs of privacy promises are read once and then scrolled past
    /// forever. The wording stays verbatim — collapsing it keeps the page
    /// scannable without quietly dropping a claim we made.
    private var privacySettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showPrivacyDetail.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    // 与下面的操作行共用同一条图标轨（固定 22pt + 12pt 间距），
                    // 这样标题、小标题和两个操作的文字都落在同一条左边界上。
                    HStack(spacing: Self.privacyIconSpacing) {
                        Image(systemName: "lock.shield")
                            .frame(width: Self.privacyIconColumn)
                        Text(L("settings.privacy.title"))
                    }
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                    Spacer()
                    if !showPrivacyDetail {
                        Text(privacySummary)
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                        .rotationEffect(.degrees(showPrivacyDetail ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(privacySummary)
            .accessibilityHint(showPrivacyDetail ? L("settings.privacy.hint_collapse") : L("settings.privacy.hint_expand"))

            if showPrivacyDetail {
                privacyLine(L("settings.privacy.line1"))
                privacyLine(L("settings.privacy.line2"))
                privacyLine(L("settings.privacy.line3"))
                privacyLine(L("settings.privacy.line4"))
                privacyLine(L("settings.privacy.line5"))
                // Google 直连的完整说法搬去了 Google Fitbit 子页面，
                // 就在断开按钮旁边——那才是会想起要问这件事的地方。
            }

            Divider()

            // 导出和删除就是隐私承诺的兑现方式，分成两张卡时中间那道边框
            // 反而把"我们承诺什么"和"你可以做什么"割开了。
            Text(L("settings.export.title"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
                .padding(.leading, Self.privacyTextInset)

            Button {
                store.prepareDataExport()
            } label: {
                privacyActionRow(L("settings.export.generate_copy"), symbol: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
            if let url = store.exportURL {
                ShareLink(item: url) {
                    privacyActionRow(L("settings.export.share_json"), symbol: "doc.badge.arrow.up")
                }
                .buttonStyle(.plain)
            }
            // 导入紧挨着导出：它俩是一对，换手机和重装 App 时用户会连着找。
            // 只补空缺、不覆盖本机已有的值，所以这里不需要二次确认。
            Button {
                isDataImporterPresented = true
            } label: {
                privacyActionRow(
                    L("settings.export.import_file"),
                    symbol: "square.and.arrow.down"
                )
            }
            .buttonStyle(.plain)
            .fileImporter(
                isPresented: $isDataImporterPresented,
                allowedContentTypes: [UTType.json]
            ) { result in
                if case let .success(url) = result {
                    store.importPersonalData(from: url)
                }
            }
            // AHDS 语义导出：只含带证据链的语义对象（标准的 Level 1），
            // 和上面的整库导出是两种承诺——那个是"你的全部数据"，
            // 这个是"AI 该看到的最小面"。
            Button {
                store.prepareAHDSExport()
            } label: {
                privacyActionRow(L("settings.export.ahds_generate"), symbol: "sparkles.rectangle.stack")
            }
            .buttonStyle(.plain)
            if let url = store.ahdsExportURL {
                ShareLink(item: url) {
                    privacyActionRow(L("settings.export.ahds_share"), symbol: "doc.badge.arrow.up")
                }
                .buttonStyle(.plain)
            }
            // 原始数据副本的容量披露。留副本是为了算法改了以后还能重算历史，
            // 但那是我们的理由，不是用户的——占了多少空间照实写，
            // 并且可以只清它、不清别的。
            if store.rawEnvelopeByteCount > 0 {
                Button {
                    store.deleteRawEnvelopes()
                } label: {
                    privacyActionRow(
                        L(
                            "settings.privacy.raw_vault_clear",
                            Self.megabytes(store.rawEnvelopeByteCount)
                        ),
                        symbol: "externaldrive.badge.minus"
                    )
                }
                .buttonStyle(.plain)
            }
            Button(role: .destructive) {
                showDeleteConfirmation = true
            } label: {
                privacyActionRow(
                    L("settings.privacy.delete_all"),
                    symbol: "trash",
                    tint: Color.pulseCoralDark
                )
            }
            .buttonStyle(.plain)
            if let message = store.privacyMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        // Privacy is important, but the green status treatment made this
        // whole settings section compete with the actual connection states.
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var privacySummary: String {
        L("settings.privacy.summary")
    }

    /// `Label` 会按各自图标的实际宽度排版，所以「生成个人数据副本」和
    /// 「删除全部个人数据」的文字起点差了两三个点——同一张卡里两行操作
    /// 对不齐，看着就是没做完。固定一条图标轨，所有文字共用一个左边界。
    /// 不足 0.1 MB 时显示 0.1 而不是 0.0——写 0.0 MB 等于说"没占空间"，
    /// 而那一行存在的意义恰恰是"它占了空间"。
    private static func megabytes(_ bytes: Int) -> String {
        String(format: "%.1f", max(Double(bytes) / 1_048_576, 0.1))
    }

    private static let privacyIconColumn: CGFloat = 22
    private static let privacyIconSpacing: CGFloat = 12
    private static var privacyTextInset: CGFloat {
        privacyIconColumn + privacyIconSpacing
    }

    private func privacyActionRow(
        _ title: String,
        symbol: String,
        tint: Color = .pulseMintDark
    ) -> some View {
        HStack(spacing: Self.privacyIconSpacing) {
            Image(systemName: symbol)
                .font(.subheadline)
                .frame(width: Self.privacyIconColumn)
            Text(title)
                .font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
    }

    private func privacyLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.privacyIconSpacing) {
            Image(systemName: "checkmark.circle.fill")
                .frame(width: Self.privacyIconColumn)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(Color.pulseMuted)
    }

    /// 夜间臂带记录。放在提醒这一组里：它和睡前准备讲的是同一件事——
    /// 把晚上这段时间照顾好。
    @ViewBuilder
    private var nightlyBandRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.headline)
                    .foregroundStyle(Color.pulseCoralDark)
                    .frame(width: 36, height: 36)
                    .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("settings.band.title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pulseInk)
                    Text(
                        store.isNightlyBandRecording
                            ? L("settings.band.recording", "\(store.nightlyBandBeatCount)")
                            : L("settings.band.detail")
                    )
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button(
                    store.isNightlyBandRecording
                        ? L("settings.band.stop")
                        : L("settings.band.start")
                ) {
                    if store.isNightlyBandRecording {
                        store.finishNightlyBandRecording()
                    } else {
                        store.startNightlyBandRecording()
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                    store.isNightlyBandRecording
                        ? Color.pulseCoralDark
                        : Color.pulseMint
                )
                .disabled(store.isMockAccount)
            }

            if let status = store.nightlyBandStatus,
               store.isNightlyBandRecording {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            }
            if let message = store.lastNightlyBandMessage {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// 选择器改动走 store 的排程方法，不直接改 UserDefaults——
    /// 改时间必须顺带替换掉已挂的那条通知。
    private var preferredBedtimeBinding: Binding<Date> {
        Binding(
            get: {
                let minutes = store.preferredBedtimeMinutes
                return Calendar.autoupdatingCurrent.date(
                    bySettingHour: minutes / 60,
                    minute: minutes % 60,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { newValue in
                Task { await store.setPreferredBedtime(newValue) }
            }
        )
    }

    private func reminderBinding(for kind: WellnessReminderKind) -> Binding<Bool> {
        Binding(
                get: {
                    switch kind {
                    case .stress:
                        store.stressRemindersEnabled
                case .hydration:
                    store.hydrationRemindersEnabled
                case .sedentary:
                    store.sedentaryRemindersEnabled
                case .eveningRoutine:
                    store.eveningRoutineRemindersEnabled
                case .healthNudge:
                    store.healthNudgeRemindersEnabled
                // 每日简报的开关长在「AI 与隐私」里，和自动分析挨着——
                // 它依赖那次分析，摆到这排定时提醒中间会让人以为是
                // 又一个闹钟。
                case .dailyBriefing:
                    store.dailyBriefingEnabled
                // 节点不在这排开关里，它跟着「自动分析」走。
                case .milestone:
                    store.autoDailyInsightEnabled
                }
            },
            set: { enabled in
                Task {
                    await store.setWellnessReminder(kind, enabled: enabled)
                }
            }
        )
    }

    /// Basics no wearable can supply. Body age needs a birth date, and
    /// several reference ranges differ by sex, so the app asks instead of
    /// silently showing an empty card.
    ///
    /// These four values are set once and then almost never touched, so a
    /// filled-in card collapses to a single summary row the same way the
    /// wellness profile does. Leaving four static rows permanently open kept
    /// pushing the things people actually come here for — connections,
    /// reminders, export — further down the screen.
    private var personalBasicsSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showBasicsDetail.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Label(L("settings.basics.title"), systemImage: "person.text.rectangle")
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                    Spacer()
                    if let summary = basicsSummary, !isBasicsExpanded {
                        Text(summary)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                        .rotationEffect(.degrees(isBasicsExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(basicsSummary ?? L("settings.basics.summary_incomplete"))
            .accessibilityHint(isBasicsExpanded ? L("settings.basics.hint_collapse") : L("settings.basics.hint_expand"))

            if isBasicsExpanded {
                Text(L("settings.basics.note"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)

                VStack(spacing: 8) {
                    basicsRow(
                        L("settings.basics.birth_date"),
                        value: store.state.birthDate.map {
                            $0.formatted(.dateTime.year().month().day())
                        } ?? L("settings.common.not_filled")
                    )
                    basicsRow(L("settings.basics.biological_sex"), value: store.state.biologicalSex.title)
                    basicsRow(
                        L("settings.basics.height"),
                        value: latestMeasurement?.heightCentimeters.map {
                            L("settings.basics.value_cm", $0.formatted(.number.precision(.fractionLength(0))))
                        } ?? L("settings.common.not_filled")
                    )
                    basicsRow(
                        L("settings.basics.weight"),
                        value: latestMeasurement.map {
                            L("settings.basics.value_kg", $0.weightKilograms.formatted(.number.precision(.fractionLength(1))))
                        } ?? L("settings.common.not_filled")
                    )
                    // 体脂率和腰围是可选项，填过才占一行——空着也列出来只会
                    // 让这张卡片看起来永远没填完。
                    if let bodyFat = latestBodyFatPercentage {
                        basicsRow(
                            L("settings.basics.body_fat"),
                            value: L("settings.basics.value_percent", bodyFat.formatted(.number.precision(.fractionLength(1))))
                        )
                    }
                    if let waist = latestWaistCentimeters {
                        basicsRow(
                            L("settings.basics.waist"),
                            value: L("settings.basics.value_cm", waist.formatted(.number.precision(.fractionLength(1))))
                        )
                    }
                }

                Button(isBasicsComplete ? L("settings.basics.edit") : L("settings.basics.fill")) {
                    showBasicsEditor = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    /// Anything still missing keeps the card open: a collapsed card that hides
    /// a blank field is how a blank field stays blank forever.
    private var isBasicsComplete: Bool {
        store.state.birthDate != nil
            && store.state.biologicalSex != .unspecified
            && latestMeasurement?.heightCentimeters != nil
            && latestMeasurement != nil
    }

    private var isBasicsExpanded: Bool {
        showBasicsDetail || !isBasicsComplete
    }

    /// Age and sex, the pair that shows at a glance the card holds the right
    /// person's data. Height and weight are too long to survive this row.
    private var basicsSummary: String? {
        guard isBasicsComplete, let birthDate = store.state.birthDate else {
            return nil
        }
        let years = Calendar.current.dateComponents(
            [.year],
            from: birthDate,
            to: Date()
        ).year
        guard let years, years >= 0 else {
            return store.state.biologicalSex.title
        }
        return L("settings.basics.age_sex", years, store.state.biologicalSex.title)
    }

    private var latestMeasurement: BodyMeasurement? {
        store.state.bodyMeasurements.last
    }

    /// 最近一次填过的值，不是最近一条记录里的值——只称重的那次不该把
    /// 上周量的腰围显示成「未填写」。
    private var latestBodyFatPercentage: Double? {
        store.state.bodyMeasurements.last { $0.bodyFatPercentage != nil }?
            .bodyFatPercentage
    }

    private var latestWaistCentimeters: Double? {
        store.state.bodyMeasurements.last { $0.waistCentimeters != nil }?
            .waistCentimeters
    }

    private func basicsRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk)
            Spacer()
            Text(value)
                .font(.subheadline.weight(value == L("settings.common.not_filled") ? .regular : .semibold))
                .foregroundStyle(
                    value == L("settings.common.not_filled") ? Color.pulseMuted : Color.pulseInk
                )
        }
        .accessibilityElement(children: .combine)
    }

    /// A chosen profile collapses to a single summary row; the four options
    /// only spread out on first run or when the user asks to change.
    private var isProfileListExpanded: Bool {
        showProfileOptions || store.wellnessProfile == nil
    }

    private var wellnessProfileSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showProfileOptions.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Label(L("settings.profile.title"), systemImage: "scope")
                        .font(.headline)
                        .foregroundStyle(Color.pulseInk)
                    Spacer()
                    if let profile = store.wellnessProfile,
                       !isProfileListExpanded {
                        Text(profile.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseMintDark)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.pulseMuted)
                        .rotationEffect(
                            .degrees(isProfileListExpanded ? 180 : 0)
                        )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(store.wellnessProfile?.title ?? L("settings.profile.summary_none"))
            .accessibilityHint(isProfileListExpanded ? L("settings.profile.hint_collapse") : L("settings.profile.hint_expand"))

            if isProfileListExpanded {
                Text(L("settings.profile.note"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)

                ForEach(WellnessProfile.allCases) { profile in
                Button {
                    store.selectWellnessProfile(profile)
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showProfileOptions = false
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: profile.systemImage)
                            .font(.headline)
                            .foregroundStyle(Color.pulseMintDark)
                            .frame(width: 36, height: 36)
                            .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(profile.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.pulseInk)
                            Text(profile.detail)
                                .font(.caption2)
                                .foregroundStyle(Color.pulseMuted)
                        }
                        Spacer()
                        Image(
                            systemName: store.wellnessProfile == profile
                                ? "checkmark.circle.fill"
                                : "circle"
                        )
                        .foregroundStyle(
                            store.wellnessProfile == profile
                                ? Color.pulseMintDark
                                : Color.pulseMuted
                        )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(store.wellnessProfile == profile ? L("settings.profile.selected") : L("settings.profile.not_selected"))
                }
            }
        }
    }
}

/// 「读取情况」原本是设置根页上的一张卡，和上面那一行讲的是同一个来源，
/// 而连接、刷新、断开又各自散在别处。全部收进这一页后，根页只剩一行状态，
/// 想管 Google 的人点进来，一次看全：读到了什么、缺什么、怎么改。
struct GoogleHealthDetailView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showDisconnectConfirmation = false
    @State private var showGoogleConnectExplanation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard

                if store.state.googleHealthCoverage.modelMapped > 0 {
                    coverageCard
                }

                if store.googleHealthConnection != .connected {
                    connectButton
                } else if !store.isMockAccount {
                    // coverageCard 只有拿到数据才出现，但断开必须随时够得到——
                    // 授权成功却一项数据都没映射到时，用户不能被困在「已连接」里出不去。
                    disconnectRow
                }

                if let message = store.integrationMessage {
                    Label(message, systemImage: store.integrationMessageSymbol)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 15))
                }

                Text(L("settings.google.token_note"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .background(Color.pulseBackground)
        .navigationTitle(L("settings.google.title"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("settings.google.disconnect_confirm_title"), isPresented: $showDisconnectConfirmation) {
            Button(L("settings.common.cancel"), role: .cancel) {}
            Button(L("settings.common.disconnect"), role: .destructive) {
                Task { await store.disconnectGoogleHealth() }
            }
        } message: {
            Text(L("settings.google.disconnect_message"))
        }
        .sheet(isPresented: $showGoogleConnectExplanation) {
            GoogleConnectExplanationView {
                showGoogleConnectExplanation = false
                Task { await store.connectGoogleHealth() }
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.headline)
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(width: 36, height: 36)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.isMockAccount ? L("settings.common.mock_badge") : store.googleHealthConnection.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            store.isMockAccount
                                ? Color.pulseMuted
                                : store.googleHealthConnection.tint
                        )
                    Text(store.googleHealthDescription)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            Text(L("settings.google.reads_fitbit_cloud"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.pulseLine) }
    }

    private var coverageCard: some View {
        let coverage = store.state.googleHealthCoverage
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("settings.google.coverage_title"), systemImage: "checkmark.shield")
                    .font(.headline)
                    .foregroundStyle(Color.pulseInk)
                Spacer()
                Text(L("settings.google.coverage_count", coverage.availableTypes, coverage.catalogTotal))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.pulseMintDark)
            }

            HStack(spacing: 8) {
                coverageBadge(L("settings.status.authorized"), value: coverage.authorizedTypes, color: .pulseBlueDark)
                coverageBadge(L("settings.status.has_data"), value: coverage.availableTypes, color: .pulseMintDark)
                coverageBadge(L("settings.status.no_samples"), value: coverage.emptyTypes, color: .pulseMuted)
                if coverage.failedTypes > 0 {
                    coverageBadge(L("settings.status.failed"), value: coverage.failedTypes, color: .pulseCoralDark)
                }
            }

            CollapsibleNote(
                title: L("settings.google.coverage_empty_note_title"),
                text: L("settings.google.coverage_empty_note_text", coverage.permissionRequiredTypes)
            )

            NavigationLink {
                GoogleHealthDiagnosticsView(
                    metrics: store.state.googleHealthMetrics
                )
            } label: {
                HStack {
                    Label(L("settings.google.per_metric_link"), systemImage: "list.bullet.clipboard")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityHint(L("settings.google.per_metric_hint"))

            Divider()

            HStack {
                Button(action: connectOrRefreshGoogleHealth) {
                    HStack(spacing: 6) {
                        if store.isConnectingGoogleHealth {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(
                                systemName: store.googleHealthConnection == .connected
                                    ? "arrow.clockwise"
                                    : "g.circle"
                            )
                        }
                        // 断开后读取情况还留在这里，按钮就不能再叫"刷新"。
                        Text(actionTitle)
                    }
                }
                .font(.subheadline.weight(.semibold))
                // 模拟账户下这个按钮点不动，颜色也得跟着说实话。
                .foregroundStyle(isRefreshDisabled ? Color.pulseMuted : Color.pulseMintDark)
                .disabled(isRefreshDisabled)
            }
            .frame(minHeight: 44)
        }
        .padding(16)
        .background(Color.pulseMintSoft.opacity(0.72), in: RoundedRectangle(cornerRadius: 18))
    }

    private var disconnectRow: some View {
        HStack {
            Spacer()
            Button(L("settings.google.disconnect_button")) {
                showDisconnectConfirmation = true
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.pulseCoralDark)
        }
        .frame(minHeight: 44)
    }

    private var connectButton: some View {
        Button(action: connectOrRefreshGoogleHealth) {
            HStack {
                if store.isConnectingGoogleHealth {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "g.circle")
                }
                Text(
                    store.isConnectingGoogleHealth
                        ? L("settings.google.connecting")
                        : L("settings.google.connect")
                )
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.pulseMint)
        .disabled(isRefreshDisabled)
    }

    /// 三处入口是同一个动作：连过了就重新读，没连过先解释一次再跳 Google。
    private func connectOrRefreshGoogleHealth() {
        if store.googleHealthConnection == .connected {
            Task { await store.connectGoogleHealth() }
        } else {
            showGoogleConnectExplanation = true
        }
    }

    private var actionTitle: String {
        if store.isConnectingGoogleHealth {
            return L("settings.common.reading")
        }
        return store.googleHealthConnection == .connected
            ? L("settings.common.refresh_data")
            : L("settings.google.reconnect")
    }

    private var isRefreshDisabled: Bool {
        store.isMockAccount
            || store.isConnectingGoogleHealth
            || store.googleHealthConnection == .unavailable
    }

    private func coverageBadge(
        _ title: String,
        value: Int,
        color: Color
    ) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.headline)
                .foregroundStyle(color)
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.pulseMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.pulseSurface.opacity(0.96), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Apple 健康的连接页。和 Google 那页对称，但少一半能力：iOS 不开放让 App
/// 撤销「健康」的读取授权，所以这一页只能停止读取、清空本机数据，剩下那步
/// 必须说清楚由谁去做、在哪一屏做——把它藏起来，用户就会以为自己退干净了。
struct AppleHealthDetailView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showDisconnectConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard

                systemAuthorizationCard

                if let message = store.integrationMessage {
                    Label(message, systemImage: store.integrationMessageSymbol)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.pulseSoft, in: RoundedRectangle(cornerRadius: 15))
                }

                if let monitorMessage = store.appleHealthSourceMonitorMessage {
                    Text(monitorMessage)
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(L("settings.apple.data_note"))
                    .font(.caption)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .background(Color.pulseBackground)
        .navigationTitle(L("settings.apple.title"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("settings.apple.disconnect_confirm_title"), isPresented: $showDisconnectConfirmation) {
            Button(L("settings.common.cancel"), role: .cancel) {}
            Button(L("settings.common.disconnect"), role: .destructive) {
                Task { await store.disconnectAppleHealth() }
            }
        } message: {
            Text(L("settings.apple.disconnect_message"))
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "heart.text.square")
                    .font(.headline)
                    .foregroundStyle(Color.pulseMintDark)
                    .frame(width: 36, height: 36)
                    .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.isMockAccount ? L("settings.common.mock_badge") : store.healthConnection.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            store.isMockAccount
                                ? Color.pulseMuted
                                : store.healthConnection.tint
                        )
                    Text(statusDetail)
                        .font(.caption2)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            HStack {
                Button {
                    Task { await store.connectHealthKit() }
                } label: {
                    HStack(spacing: 6) {
                        if store.isConnectingHealth {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(
                                systemName: store.healthConnection == .connected
                                    ? "arrow.clockwise"
                                    : "heart.circle"
                            )
                        }
                        Text(actionTitle)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isActionDisabled ? Color.pulseMuted : Color.pulseMintDark)
                .disabled(isActionDisabled)

                Spacer()

                if store.healthConnection == .connected, !store.isMockAccount {
                    Button(L("settings.apple.disconnect_button")) {
                        showDisconnectConfirmation = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pulseCoralDark)
                }
            }
            .frame(minHeight: 44)
        }
        .padding(16)
        .background(Color.pulseMintSoft.opacity(0.72), in: RoundedRectangle(cornerRadius: 18))
    }

    /// 断开之后最容易被误解的一件事：系统里那个开关还是开着的。
    /// 与其让用户以为 App 在偷读，不如把路径写全，并给一个能直接跳过去的入口。
    private var systemAuthorizationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("settings.apple.system_auth_title"), systemImage: "lock.shield")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseInk)
            Text(L("settings.apple.system_auth_text"))
                .font(.caption)
                .foregroundStyle(Color.pulseMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else {
                    return
                }
                UIApplication.shared.open(url)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.forward.app")
                    Text(L("settings.apple.open_system_settings"))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pulseMintDark)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.pulseSurface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.pulseLine)
        }
    }

    private var statusDetail: String {
        if store.isMockAccount {
            return L("settings.apple.status_mock")
        }
        if store.appleHealthDisconnected {
            return L("settings.apple.status_disconnected")
        }
        return store.healthConnection == .connected
            ? L("settings.apple.status_connected")
            : L("settings.apple.status_not_connected")
    }

    private var actionTitle: String {
        if store.isConnectingHealth {
            return L("settings.common.reading")
        }
        return store.healthConnection == .connected
            ? L("settings.common.refresh_data")
            : L("settings.apple.connect")
    }

    private var isActionDisabled: Bool {
        store.isMockAccount || store.isConnectingHealth
    }
}

struct GoogleHealthDiagnosticsView: View {
    let metrics: [GoogleHealthMetricSummary]

    /// 按分组身份分组、按固定顺序排列，标题才现翻。
    ///
    /// 过去这里是 `Set(metrics.map(\.category)).sorted()`——按显示名的字典序
    /// 排。那样一换语言，分组顺序会整个重排，同一批数据在两种语言下长得完全
    /// 不一样。
    private var categories: [GoogleHealthCategory] {
        let present = Set(metrics.map(\.categoryKind))
        return GoogleHealthCategory.displayOrder.filter(present.contains)
    }

    var body: some View {
        Group {
            if metrics.isEmpty {
                ContentUnavailableView(
                    L("settings.google.diagnostics_empty_title"),
                    systemImage: "list.bullet.clipboard",
                    description: Text(L("settings.google.diagnostics_empty_desc"))
                )
            } else {
                List {
                    ForEach(categories, id: \.self) { category in
                        Section(category.title) {
                            ForEach(metrics.filter { $0.categoryKind == category }) { metric in
                                NavigationLink {
                                    GoogleHealthMetricDetailView(metric: metric)
                                } label: {
                                    HStack(alignment: .top, spacing: 12) {
                                        Image(systemName: statusSymbol(metric.status))
                                            .foregroundStyle(statusColor(metric.status))
                                            .frame(width: 24, height: 24)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(metric.displayTitle)
                                                .font(.subheadline.weight(.semibold))
                                            Text(metric.statusExplanation)
                                                .font(.caption)
                                                .foregroundStyle(Color.pulseMuted)
                                                .fixedSize(horizontal: false, vertical: true)
                                            if let action = metric.recoveryActionTitle {
                                                Text(action)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(Color.pulseMintDark)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        Text(statusLabel(metric.status))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(statusColor(metric.status))
                                    }
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(L("settings.google.diagnostics_title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statusLabel(_ status: GoogleHealthMetricStatus) -> String {
        switch status {
        case .available: L("settings.status.has_data")
        case .empty: L("settings.status.no_samples")
        case .error: L("settings.status.failed")
        case .permissionRequired: L("settings.status.needs_permission")
        }
    }

    private func statusDetail(_ metric: GoogleHealthMetricSummary) -> String {
        metric.statusExplanation
    }

    private func statusSymbol(_ status: GoogleHealthMetricStatus) -> String {
        switch status {
        case .available: "checkmark.circle.fill"
        case .empty: "minus.circle"
        case .error: "exclamationmark.triangle.fill"
        case .permissionRequired: "lock.circle"
        }
    }

    private func statusColor(_ status: GoogleHealthMetricStatus) -> Color {
        switch status {
        case .available: .pulseMintDark
        case .empty: .pulseMuted
        case .error: .pulseCoralDark
        case .permissionRequired: .pulseAmberDark
        }
    }
}

private struct IntegrationRow: View {
    let symbol: String
    let title: String
    let detail: String
    let status: AppStore.ConnectionState
    var statusLabel: String? = nil
    /// When present, the whole row triggers this connect flow — the status
    /// capsule alone used to look tappable but did nothing.
    var action: (() -> Void)? = nil
    /// Set when the row is already wrapped in a NavigationLink: the row draws
    /// the chevron but leaves the tap handling to the link.
    var showsDisclosure = false

    var body: some View {
        if let action {
            Button(action: action) {
                content(showsChevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint(actionAccessibilityHint)
        } else {
            content(showsChevron: showsDisclosure)
        }
    }

    private var actionAccessibilityHint: String {
        status == .connected
            ? L("settings.integration.hint_refresh", title)
            : L("settings.integration.hint_connect", title)
    }

    private func content(showsChevron: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(Color.pulseMintDark)
                .frame(width: 36, height: 36)
                .background(Color.pulseMintSoft, in: RoundedRectangle(cornerRadius: 11))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .lineLimit(2)
            }

            Spacer()

            if showsChevron {
                Text(statusLabel ?? status.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(status.tint)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.pulseMuted)
            } else {
                Text(statusLabel ?? status.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(status.tint)
            }
        }
        .padding(14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("settings.integration.a11y_label", title, detail))
        .accessibilityValue(statusLabel ?? status.label)
    }
}

/// A caveat people read once and then scroll past on every later visit.
/// The text is kept verbatim and one tap away — honesty is about the claim
/// being reachable, not about it occupying a third of the screen forever.
private struct CollapsibleNote: View {
    let title: String
    let text: String

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                    Text(title)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pulseMuted)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? L("settings.note.hint_collapse") : L("settings.note.hint_expand"))

            if isExpanded {
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ReminderToggleRow: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    @Binding var isOn: Bool
    let isUpdating: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.pulseInk)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Color.pulseMuted)
            }

            Spacer()

            if isUpdating {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 46)
            } else {
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .tint(color)
            }
        }
        .padding(14)
        .disabled(isUpdating)
    }
}

struct GoogleConnectExplanationView: View {
    let onContinue: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("settings.google.explain_title"))
                            .font(.title2.bold())
                            .foregroundStyle(Color.pulseInk)
                        Text(L("settings.google.reads_fitbit_cloud"))
                            .font(.subheadline)
                            .foregroundStyle(Color.pulseMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label(L("settings.google.direct_connect_title"), systemImage: "lock.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pulseInk)
                        Text(L("settings.google.direct_connect_text"))
                            .font(.caption)
                            .foregroundStyle(Color.pulseMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color.pulseMintSoft,
                        in: RoundedRectangle(cornerRadius: 16)
                    )

                    VStack(alignment: .leading, spacing: 12) {
                        stepRow(
                            index: 1,
                            text: L("settings.google.step1")
                        )
                        stepRow(
                            index: 2,
                            text: L("settings.google.step2")
                        )
                        stepRow(
                            index: 3,
                            text: L("settings.google.step3")
                        )
                    }

                    Text(L("settings.google.read_only_note"))
                        .font(.caption)
                        .foregroundStyle(Color.pulseMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .background(Color.pulseBackground)
            .navigationTitle(L("settings.google.connect"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button(action: onContinue) {
                        Text(L("settings.common.continue"))
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.pulseMint)

                    Button(L("settings.google.not_now")) { dismiss() }
                        .font(.subheadline)
                        .foregroundStyle(Color.pulseMuted)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .background(.bar)
            }
        }
    }

    private func stepRow(index: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index)")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.pulseMintDark)
                .frame(width: 24, height: 24)
                .background(Color.pulseMintSoft, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Color.pulseInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
