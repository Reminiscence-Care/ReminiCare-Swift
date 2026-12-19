import ReminiCareKit
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private let config = ConfigStore.shared
    @State private var values: [String: String] = [:]
    @State private var llm = "nvidia"
    @State private var image = "cloudflare"
    @State private var speech = SpeechProvider.yating.rawValue
    @State private var fallback = TaiwaneseTtsFallback.llmThenLegacy
    @State private var taiLoProvider = TaiLoModelSettings.defaultProvider
    @State private var saving = false
    @State private var validationError: String?
    @State private var health: [ServiceKind: HealthResult] = [:]
    @State private var checking: Set<ServiceKind> = []
    @State private var keyWorkerStatus: String?
    @State private var fetchingKeys = false
    @State private var models: (provider: String, ids: [String]) = ("", [])
    @State private var modelStatus: String?
    @State private var fetchingModels = false
    private let history = HealthHistory()

    private var visibleKeys: [String] {
        var keys = [ConfigStore.llmKey(llm), ConfigStore.llmModelKey(llm), ConfigStore.imageKey(image)]
        switch SpeechProvider(speech) {
        case .ncku:
            keys += ["NCKU_TTS_TOKEN", "NCKU_STT_TOKEN"]
            if fallback.usesLlm {
                keys.append(ConfigKey.taiLoModel)
                keys.append(taiLoProvider == TaiLoModelSettings.followCurrent
                    ? ConfigStore.llmKey(llm)
                    : ConfigStore.llmKey(taiLoProvider))
            }
        case .yatingDirect:
            keys.append("YATING_API_KEY")
        case .yating:
            keys += [ConfigKey.speechWorkerToken, ConfigKey.speechWorkerURL]
        }
        keys += [ConfigKey.maxRecord, ConfigKey.introSilence, ConfigKey.chatSilence]
        if llm == "custom" { keys.append("CUSTOM_LLM_BASE_URL") }
        if image == "custom" { keys += ["CUSTOM_IMAGE_BASE_URL", "CUSTOM_IMAGE_MODEL"] }
        if image == "cloudflare" { keys.append("CLOUDFLARE_IMAGE_WORKER_URL") }
        keys.append(ConfigKey.errorReportURL)
        return keys
    }

    private var llmInfo: String {
        switch llm {
        case "nvidia": "https://integrate.api.nvidia.com/v1"
        case "openai": "https://api.openai.com/v1"
        case "gemini": "https://generativelanguage.googleapis.com/v1beta/openai"
        case "groq": "https://api.groq.com/openai/v1"
        default: "自訂 OpenAI-compatible 端點與模型"
        }
    }

    private var imageInfo: String {
        switch image {
        case "cloudflare": "FLUX.2 Klein 4B（支援生成與改圖，透過安全 Worker）"
        case "siliconflow": "https://api.siliconflow.com/v1  •  Qwen/Qwen-Image（支援改圖）"
        case "openai": "https://api.openai.com/v1  •  gpt-image-2"
        default: "自訂 OpenAI-compatible 端點（僅標準生成）"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("語言模型", selection: $llm) {
                        Text("NVIDIA").tag("nvidia")
                        Text("OpenAI").tag("openai")
                        Text("Google Gemini").tag("gemini")
                        Text("Groq").tag("groq")
                        Text("Custom OpenAI-compatible").tag("custom")
                    }
                    Text("LLM：\(llmInfo)").font(.footnote).foregroundStyle(.secondary)
                    Picker("生圖服務", selection: $image) {
                        Text("Cloudflare Workers AI（支援改圖）").tag("cloudflare")
                        Text("SiliconFlow（支援改圖）").tag("siliconflow")
                        Text("OpenAI").tag("openai")
                        Text("Custom OpenAI-compatible（僅生成）").tag("custom")
                    }
                    Text("生圖：\(imageInfo)").font(.footnote).foregroundStyle(.secondary)
                    Picker("語音服務", selection: $speech) {
                        ForEach(SpeechProvider.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                    }
                    if SpeechProvider(speech) == .yating {
                        Text("語音經 ReminiCare Worker 轉送：只用一般 HTTPS，學校或公司網路擋 WebSocket 時也能辨識；雅婷 Key 放在 Worker，這裡只填 App Token。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if speech == "ncku" {
                        Picker("台語語音備援", selection: $fallback) {
                            ForEach(TaiwaneseTtsFallback.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        if fallback.usesLlm {
                            Picker("轉台羅使用的語言模型", selection: $taiLoProvider) {
                                ForEach(TaiLoModelSettings.providers, id: \.id) { Text($0.label).tag($0.id) }
                            }
                        }
                        Picker("成大語音辨識模型", selection: choice(ConfigKey.nckuSttModel, default: NckuSttModel.medical.rawValue)) {
                            ForEach(NckuSttModel.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                        }
                        if NckuSttModel.parse(values[ConfigKey.nckuSttModel]) == .medical {
                            Toggle("台語辨識結果用 AI 轉成華語", isOn: toggle(ConfigKey.nckuSttToMandarin, default: true))
                            Text("這個模型把台語寫成台語漢字（例如「我細漢佇溪仔邊掠魚仔」），開啟後先用上方的語言模型翻成華語再生圖；失敗時沿用原文。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Text("台語：成大台語伺服器無法直接念漢字時，先用上方選的模型轉成台羅再合成（OpenAI 預設 gpt-4.1）；仍失敗才改用音質較差的舊伺服器。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(ConfigStore.fields.filter { visibleKeys.contains($0.key) }) { field in
                        fieldRow(field)
                    }
                }
                Section {
                    Toggle("從 Key Worker 取得 Key", isOn: toggle(ConfigKey.keyWorkerEnabled, default: false))
                    if values[ConfigKey.keyWorkerEnabled] == "true" {
                        ForEach(ConfigStore.fields.filter { [ConfigKey.keyWorkerURL, ConfigKey.keyWorkerToken].contains($0.key) }) { field in
                            fieldRow(field)
                        }
                        HStack {
                            Button(fetchingKeys ? "取得中…" : "立即取得") { fetchKeys() }
                                .disabled(fetchingKeys)
                            if let keyWorkerStatus {
                                Text(keyWorkerStatus).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text("開啟後，App 每次啟動都會向 Worker 取得成大 STT／TTS Token、語音 Worker Token、Cloudflare 生圖 Token，並覆蓋手動填的值；Worker 連不上時沿用已存的值。要改用手動填的值請關閉。語言模型和 OpenAI 生圖的 Key 一律在上方手動填。")
                }
                Section("語音辨識文字") {
                    ForEach(ConfigStore.fields.filter { $0.key == ConfigKey.taigiAsrURL }) { field in
                        fieldRow(field)
                    }
                    Text("填入自架的 Taiwan Tongues 網址後，辨識一律改用它（國語、台語都聽得懂，台語直接輸出華語），優先於下方的 Apple 離線辨識；清空就恢復原本的辨識。架設的電腦必須開著。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("國語辨識改用 Apple 離線辨識", isOn: toggle(ConfigKey.appleSpeech, default: false))
                    Text(AppleSpeechRecognizer.isSupportedOS
                        ? "用 iPad 內建的繁體中文語音模型（iPadOS 26 的 SpeechAnalyzer），不花額度，錄音不會離開 iPad；第一次使用會先下載模型，需要網路。只聽得懂國語，台語請關掉。語音播放仍用上方選的服務。"
                        : "Apple 離線辨識需要 iPadOS 26 以上，這台 iPad 開啟後無法辨識。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("用 AI 校正辨識錯字", isOn: toggle(ConfigKey.transcriptCorrection, default: true))
                    Text("依照當下的問題修正同音、近音錯字（例如「字過，不」→「織過布」），不增刪內容。會多花幾秒，使用上方的語言模型與 Key；失敗時沿用原文。自我介紹的稱呼不會自動改字。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("生圖前確認辨識文字", isOn: toggle(ConfigKey.transcriptConfirmation, default: false))
                    Text("開啟後，每次回答與修圖要求都會先顯示「我聽到的是…」，按「對，繼續」才產生照片，也可以修改文字或重新錄音。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let validationError {
                    Section { Text(validationError).foregroundStyle(.red) }
                }
                Section {
                    ForEach(ServiceKind.allCases, id: \.self) { kind in
                        healthRow(kind)
                    }
                } header: {
                    HStack {
                        Text("服務狀態")
                        Spacer()
                        Button("全部檢查") { checkAll() }
                            .font(.subheadline)
                            .disabled(!checking.isEmpty)
                    }
                } footer: {
                    Text("用上方目前填的值測試（不必先儲存）。只送最小的請求：不會產生圖片，語言模型約用十幾個字的額度。")
                }
                Section("診斷") {
                    NavigationLink {
                        RecordingTestView()
                    } label: {
                        Label("錄音測試", systemImage: "waveform.badge.mic")
                    }
                    NavigationLink {
                        NetworkCheckView()
                    } label: {
                        Label("網路檢測", systemImage: "network")
                    }
                    UpdateRow()
                }
            }
            .navigationTitle("ReminiCare AI 設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "儲存中…" : "儲存並套用") { save() }.disabled(saving)
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear(perform: loadValues)
    }

    @ViewBuilder
    private func fieldRow(_ field: ConfigField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(field.displayName).font(.subheadline).foregroundStyle(.secondary)
            Group {
                if field.isSecure {
                    SecureField(field.hint, text: binding(field.key))
                } else {
                    TextField(field.hint, text: binding(field.key))
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if let help = help(field.key) {
                Text(help).font(.caption).foregroundStyle(.secondary)
            }
            if field.key == ConfigStore.llmModelKey(llm) {
                HStack {
                    Button(fetchingModels ? "取得中…" : "取得模型清單") { fetchModels() }
                        .buttonStyle(.borderless)
                        .disabled(fetchingModels)
                    if models.provider == llm, !models.ids.isEmpty {
                        Menu("選擇模型（\(models.ids.count)）") {
                            ForEach(models.ids, id: \.self) { id in
                                Button(id) { values[field.key] = id }
                            }
                        }
                    }
                    if let modelStatus {
                        Text(modelStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Fills the form with the Worker's keys; "儲存並套用" saves them.
    private func fetchKeys() {
        let url = values[ConfigKey.keyWorkerURL] ?? ""
        let token = values[ConfigKey.keyWorkerToken] ?? ""
        fetchingKeys = true
        keyWorkerStatus = nil
        Task {
            do throws(KeyWorker.Failure) {
                let keys = try await KeyWorker.fetch(baseURL: url, token: token)
                values.merge(keys) { _, new in new }
                keyWorkerStatus = "取得 \(keys.count) 個，按「儲存並套用」後生效"
            } catch {
                keyWorkerStatus = error.message
            }
            fetchingKeys = false
        }
    }

    /// Lists the current provider's models with the key typed above.
    private func fetchModels() {
        let provider = llm
        let settings = ServiceFactory(config: ConfigStore(values: formValues)).llmConfig()
        let key = values[settings.apiKeyReference] ?? ""
        fetchingModels = true
        modelStatus = nil
        Task {
            do throws(LlmModelList.Failure) {
                let ids = try await LlmModelList.fetch(baseURL: settings.baseURL, apiKey: key)
                models = (provider, ids)
                modelStatus = ids.isEmpty ? "清單是空的，請手動輸入" : nil
            } catch {
                modelStatus = error.message
            }
            fetchingModels = false
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    /// A setting chosen from fixed values; an empty value means `default`.
    private func choice(_ key: String, default fallback: String) -> Binding<String> {
        Binding(get: { (values[key] ?? "").isEmpty ? fallback : values[key]! }, set: { values[key] = $0 })
    }

    /// A "true"/"false" setting as a switch; an empty value means `default`.
    private func toggle(_ key: String, default on: Bool) -> Binding<Bool> {
        Binding(
            get: { (values[key] ?? "").isEmpty ? on : values[key] == "true" },
            set: { values[key] = $0 ? "true" : "false" }
        )
    }

    private func help(_ key: String) -> String? {
        switch key {
        case ConfigKey.introSilence, ConfigKey.chatSilence: "開始說話後，連續安靜這段時間才自動結束；尚未說話最多等待 15 秒。"
        case ConfigKey.maxRecord: "單次錄音總時限，與說完後等待時間分開計算。"
        default: nil
        }
    }

    private func loadValues() {
        try? config.load()
        values = Dictionary(uniqueKeysWithValues: ConfigStore.fields.map { ($0.key, config.value($0.key)) })
        llm = config.value(ConfigKey.llmProvider)
        image = config.value(ConfigKey.imageProvider)
        speech = config.value(ConfigKey.speechProvider)
        fallback = TaiwaneseTtsFallback.parse(config.value(ConfigKey.taiwaneseFallback))
        taiLoProvider = TaiLoModelSettings.parseProvider(config.value(ConfigKey.taiLoProvider))
    }

    /// The form as it stands, saved or not.
    private var formValues: [String: String] {
        var updated = values
        updated[ConfigKey.llmProvider] = llm
        updated[ConfigKey.imageProvider] = image
        updated[ConfigKey.speechProvider] = speech
        updated[ConfigKey.taiwaneseFallback] = fallback.rawValue
        updated[ConfigKey.taiLoProvider] = taiLoProvider
        return updated
    }

    private var checker: ServiceHealthChecker {
        ServiceHealthChecker(config: ConfigStore(values: formValues.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }))
    }

    @ViewBuilder
    private func healthRow(_ kind: ServiceKind) -> some View {
        let provider = checker.providerName(kind)
        let result = health[kind].flatMap { $0.provider == provider ? $0 : nil } ?? history.latest(kind, provider: provider)
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(color(result?.status))
                .frame(width: 12, height: 12)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(kind.label)：\(provider)").font(.subheadline)
                if checking.contains(kind) {
                    Text("檢查中…").font(.caption).foregroundStyle(.secondary)
                } else if let result {
                    let code = result.statusCode.map { "（HTTP \($0)）" } ?? ""
                    Text("\(result.status.label)\(code)・\(result.checkedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(result.status.isUsable ? Color.secondary : Color.red)
                    if !result.status.isUsable || result.status == .unverifiable {
                        Text(result.status.advice).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("尚未檢查").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if checking.contains(kind) {
                ProgressView()
            } else {
                Button("測試") { check(kind) }.buttonStyle(.borderless)
            }
        }
    }

    private func color(_ status: HealthStatus?) -> Color {
        switch status {
        case nil: .gray
        case .ok?: .green
        case .unverifiable?, .slow?, .rateLimited?: .orange
        default: .red
        }
    }

    private func check(_ kind: ServiceKind) {
        let checker = checker
        checking.insert(kind)
        Task {
            let result = await checker.check(kind)
            history.save(result)
            health[kind] = result
            checking.remove(kind)
        }
    }

    private func checkAll() {
        for kind in ServiceKind.allCases where !checking.contains(kind) { check(kind) }
    }

    private func save() {
        let updated = formValues
        if let error = config.validate(updated) {
            validationError = error
            return
        }
        saving = true
        validationError = nil
        do {
            try config.save(updated)
            dismiss()
        } catch {
            saving = false
            validationError = "設定儲存失敗，原設定已保留，請重試。"
        }
    }
}
