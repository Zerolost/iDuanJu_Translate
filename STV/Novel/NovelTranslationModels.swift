import SwiftUI

struct NovelTranslationRoleModelPicker: View {
  let title: String
  let fallback: String
  let models: [NovelTranslationModelProfile]
  @Binding var selection: String
  let identifier: String

  private var selectedName: String {
    models.first(where: { (profile: NovelTranslationModelProfile) -> Bool in profile.modelID == selection })?.displayName ?? fallback
  }

  var body: some View {
    Menu {
      Button {
        selection = ""
      } label: {
        if selection.isEmpty { Label(fallback, systemImage: "checkmark") }
        else { Text(fallback) }
      }
      .accessibilityIdentifier("\(identifier).option.none")
      ForEach(models) { (profile: NovelTranslationModelProfile) in
        Button {
          selection = profile.modelID
        } label: {
          if selection == profile.modelID { Label(profile.displayName, systemImage: "checkmark") }
          else { Text(profile.displayName) }
        }
        .accessibilityIdentifier("\(identifier).option.\(profile.modelID)")
      }
    } label: {
      HStack(spacing: 10) {
        Text(title).foregroundStyle(STVTheme.text)
        Spacer(minLength: 8)
        Text(selectedName).foregroundStyle(STVTheme.secondary).multilineTextAlignment(.trailing)
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 11, weight: .semibold)).foregroundStyle(STVTheme.tertiary)
      }
      .font(.system(size: 14, weight: .medium))
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityValue(selectedName)
    .accessibilityHint("仅修改草稿，能力来自元数据且未自动验证")
    .accessibilityIdentifier(identifier)
  }
}

struct NovelTranslationModelManagerView: View {
  @Environment(\.dismiss) private var dismiss
  @Binding var configuration: NovelTranslationConfiguration
  let key: String
  let authorizationHeader: String
  @State private var catalog: [NovelTranslationModelCatalogEntry] = []
  @State private var selectedCatalogIDs: Set<String> = []
  @State private var manualModelID = ""
  @FocusState private var manualModelFocused: Bool
  @State private var fetching: Bool = false
  @State private var catalogTask: Task<Void, Never>?
  @State private var catalogGeneration: UUID = UUID()
  @State private var catalogMessage: String?
  @State private var editingModel: NovelTranslationModelProfile?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          section("已添加模型") {
            Text("点按列表行选择文本翻译模型；视觉与语音在翻译设置的「模型角色」中选择。所有模型共用当前接口、凭据与 API 格式，服务商名称只是元数据标签。此处的修改也需返回后保存翻译设置才会持久化。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
            if configuration.models.isEmpty {
              Text("尚未添加模型。可从接口获取列表，也可以手动添加模型 ID。")
                .font(.system(size: 13)).foregroundStyle(STVTheme.secondary)
            }
            ForEach(configuration.models) { profile in
              modelRow(profile)
              if profile.identifier != configuration.models.last?.identifier { Divider().overlay(STVTheme.hairline) }
            }
          }

          section("从服务商添加") {
            Button {
              catalogTask = Task { await fetchCatalog() }
            } label: {
              HStack(spacing: 9) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(STVTheme.accent)
                Text("获取上游模型列表")
                Spacer()
                Image(systemName: "arrow.clockwise").foregroundStyle(STVTheme.secondary)
              }
              .font(.system(size: 14, weight: .semibold))
              .contentShape(Rectangle())
            }
            .translationProgressRing(progress: nil, inset: 1, isActive: fetching, shape: .roundedRectangle(10))
            .buttonStyle(.plain)
            .disabled(fetching)
            .accessibilityIdentifier("translation.models.fetch")
            Text("按当前 API 格式获取服务商模型目录。凭据仅发送到填写的地址，不跟随重定向；HTTP 不加密传输。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
            if let catalogMessage {
              Text(catalogMessage).font(.system(size: 12)).foregroundStyle(STVTheme.secondary).textSelection(.enabled)
            }
            if !catalog.isEmpty {
              HStack {
                Text("发现 \(catalog.count) 个模型").font(.system(size: 12, weight: .medium)).foregroundStyle(STVTheme.secondary)
                Spacer()
                Button("全选") { selectedCatalogIDs = Set(catalog.map(\.modelID)) }
                  .font(.system(size: 12, weight: .semibold)).foregroundStyle(STVTheme.accent)
                Button("清空") { selectedCatalogIDs.removeAll() }
                  .font(.system(size: 12, weight: .semibold)).foregroundStyle(STVTheme.secondary)
              }
              ForEach(catalog) { entry in
                Button {
                  if selectedCatalogIDs.contains(entry.modelID) { selectedCatalogIDs.remove(entry.modelID) }
                  else { selectedCatalogIDs.insert(entry.modelID) }
                } label: {
                  HStack(spacing: 10) {
                    Image(systemName: selectedCatalogIDs.contains(entry.modelID) ? "checkmark.circle.fill" : "circle")
                      .foregroundStyle(selectedCatalogIDs.contains(entry.modelID) ? STVTheme.accent : STVTheme.tertiary)
                    VStack(alignment: .leading, spacing: 2) {
                      Text(entry.displayName).font(.system(size: 13, weight: .medium)).foregroundStyle(STVTheme.text)
                      Text(entry.modelID).font(.system(size: 11, design: .monospaced)).foregroundStyle(STVTheme.secondary)
                    }
                    Spacer(minLength: 0)
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("translation.models.catalog.\(entry.modelID)")
              }
              Button(action: addSelectedCatalogModels) {
                Label("添加所选模型（\(selectedCatalogIDs.count)）", systemImage: "plus.circle.fill")
                  .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                  .frame(maxWidth: .infinity).frame(height: 46)
                  .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(STVTheme.accent))
              }
              .buttonStyle(PressScale(scale: 0.98))
              .disabled(selectedCatalogIDs.isEmpty)
              .accessibilityIdentifier("translation.models.addSelected")
            }
          }

          section("手动添加") {
            TextField("模型 ID", text: $manualModelID)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .focused($manualModelFocused)
              .submitLabel(.done)
              .onSubmit { manualModelFocused = false }
              .accessibilityIdentifier("translation.models.manualID")
            Button(action: addManualModel) {
              Label("添加模型", systemImage: "plus")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(STVTheme.accent)
                .frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(.plain)
            .disabled(manualModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("translation.models.manualAdd")
          }
        }
        .padding(16)
      }
      .compatOnChange(of: configuration.models.map(\.modelID)) { _ in filterAddedCatalogModels() }
      .scrollDismissesKeyboard(.interactively)
      .accessibilityIdentifier("translation.models.scroll")
      .background(STVTheme.bg.ignoresSafeArea())
      .onDisappear {
        catalogTask?.cancel()
        catalogTask = nil
        catalogGeneration = UUID()
        fetching = false
      }
      .navigationTitle("模型列表")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { dismiss() }.fontWeight(.semibold)
            .accessibilityIdentifier("translation.models.done")
        }
      }
      .sheet(item: $editingModel) { profile in
        NovelTranslationModelDetailView(profile: profile, configuration: configuration, key: key, authorizationHeader: authorizationHeader) { updated in
          var next = configuration
          var saved = updated
          let wasActive = next.model == profile.modelID
          next.upsertModel(saved)
          if wasActive && saved.isHidden {
            next.model = next.models.first(where: { !$0.isHidden && $0.identifier != saved.identifier })?.modelID ?? ""
          } else if wasActive {
            next.model = saved.modelID
          }
          configuration = next
          editingModel = nil
        }
      }
    }
  }

  private func modelRow(_ profile: NovelTranslationModelProfile) -> some View {
    HStack(spacing: 10) {
      Button {
        guard !profile.isHidden else { return }
        configuration.model = profile.modelID
      } label: {
        HStack(spacing: 10) {
          Image(systemName: configuration.model == profile.modelID ? "largecircle.fill.circle" : "circle")
            .foregroundStyle(configuration.model == profile.modelID ? STVTheme.accent : STVTheme.tertiary)
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text(profile.displayName).font(.system(size: 14, weight: .semibold)).foregroundStyle(STVTheme.text)
              if profile.isHidden { Text("隐藏").font(.system(size: 10, weight: .semibold)).foregroundStyle(STVTheme.secondary) }
            }
            Text(profile.modelID).font(.system(size: 11, design: .monospaced)).foregroundStyle(STVTheme.secondary).lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(profile.isHidden)
      .accessibilityIdentifier("translation.models.active.\(profile.modelID)")
      .accessibilityHint("选择为文本翻译模型，仅修改草稿")
      Button { editingModel = profile } label: {
        Image(systemName: "slider.horizontal.3")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(STVTheme.accent)
          .frame(width: 38, height: 38)
          .liquidGlass(Circle(), interactive: true)
      }
      .buttonStyle(GlassPress())
      .accessibilityLabel("设置 \(profile.displayName)")
      .accessibilityIdentifier("translation.models.settings.\(profile.modelID)")
      Button(role: .destructive) {
        var next = configuration
        next.removeModel(profile.identifier)
        configuration = next
      } label: {
        Image(systemName: "minus.circle")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(STVTheme.accentWarm)
          .frame(width: 34, height: 38)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("移除 \(profile.displayName)")
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(role: .destructive) {
        var next = configuration
        next.removeModel(profile.identifier)
        configuration = next
      } label: { Label("移除", systemImage: "trash") }
    }
  }

  @MainActor
  private func fetchCatalog() async {
    guard !fetching else { return }
    let token: UUID = UUID()
    catalogGeneration = token
    fetching = true
    catalogMessage = nil
    defer {
      if catalogGeneration == token {
        fetching = false
        catalogTask = nil
      }
    }
    do {
      let fetched: [NovelTranslationModelCatalogEntry] = try await NovelTranslationClient(config: configuration, key: key, authorizationHeader: authorizationHeader).models()
      try Task.checkCancellation()
      guard catalogGeneration == token else { return }
      catalog = fetched.filter { entry in !configuration.models.contains(where: { $0.modelID == entry.modelID }) }
      selectedCatalogIDs = Set(catalog.map(\.modelID))
      if catalog.isEmpty {
        catalogMessage = fetched.isEmpty ? "接口成功，但没有返回模型 ID。" : "上游返回的模型都已添加。"
      }
    } catch is CancellationError {
    } catch {
      guard catalogGeneration == token else { return }
      catalogMessage = "获取失败：\(error.localizedDescription)"
    }
  }

  private func filterAddedCatalogModels() {
    guard !catalog.isEmpty else { return }
    let added: Set<String> = Set(configuration.models.map(\.modelID))
    catalog.removeAll { added.contains($0.modelID) }
    selectedCatalogIDs.formIntersection(Set(catalog.map(\.modelID)))
  }

  private func addSelectedCatalogModels() {
    var next = configuration
    for entry in catalog where selectedCatalogIDs.contains(entry.modelID) {
      guard !next.models.contains(where: { $0.modelID == entry.modelID }) else { continue }
      next.upsertModel(entry.makeProfile(providerName: configuration.providerName))
    }
    configuration = next
    filterAddedCatalogModels()
    selectedCatalogIDs.removeAll()
  }

  private func addManualModel() {
    let modelID = manualModelID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !modelID.isEmpty else { return }
    var next = configuration
    if let existing = next.models.first(where: { $0.modelID == modelID }) {
      if existing.isHidden {
        catalogMessage = "该模型已存在但已隐藏，请在模型设置中取消隐藏。"
      } else {
        next.setActiveModel(existing.modelID)
        configuration = next
        catalogMessage = "该模型已存在，已切换到现有档案。"
      }
      return
    }
    next.upsertModel(NovelTranslationModelProfile(modelID: modelID, providerName: configuration.providerName))
    configuration = next
    manualModelID = ""
    catalogMessage = "已添加模型 \(modelID)"
  }

  private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text)
      VStack(alignment: .leading, spacing: 12) {
        content()
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .liquidGlass(corner: 22, tone: .panel)
    }
  }
}

struct NovelTranslationModelDetailView: View {
  @Environment(\.dismiss) private var dismiss
  let profile: NovelTranslationModelProfile
  let configuration: NovelTranslationConfiguration
  let key: String
  let authorizationHeader: String
  let onSave: (NovelTranslationModelProfile) -> Void
  @State private var modelID: String
  @State private var displayName: String
  @State private var providerName: String
  @State private var contextWindow: String
  @State private var maxOutputTokens: String
  @State private var supportsReasoning: Bool
  @State private var isHidden: Bool
  @State private var supportsImageInput: Bool
  @State private var supportsPDFInput: Bool
  @State private var supportsAudioInput: Bool
  @State private var supportsVideoInput: Bool
  @State private var supportsImageOutput: Bool
  @State private var supportsAudioOutput: Bool
  @State private var testing: Bool = false
  @State private var quickTestProgress: Double?
  @State private var quickTestTask: Task<Void, Never>?
  @State private var quickTestGeneration: UUID = UUID()
  @State private var quickTestResult: NovelTranslationQuickTestResult?
  @State private var quickTestError: String?

  init(profile: NovelTranslationModelProfile, configuration: NovelTranslationConfiguration, key: String, authorizationHeader: String, onSave: @escaping (NovelTranslationModelProfile) -> Void) {
    self.profile = profile
    self.configuration = configuration
    self.key = key
    self.authorizationHeader = authorizationHeader
    self.onSave = onSave
    _modelID = State(initialValue: profile.modelID)
    _displayName = State(initialValue: profile.displayName)
    _providerName = State(initialValue: profile.providerName)
    _contextWindow = State(initialValue: profile.effectiveContextWindow == 0 ? "" : String(profile.effectiveContextWindow))
    _maxOutputTokens = State(initialValue: profile.effectiveMaxOutputTokens == 0 ? "" : String(profile.effectiveMaxOutputTokens))
    _supportsReasoning = State(initialValue: profile.supportsReasoning)
    _isHidden = State(initialValue: profile.isHidden)
    _supportsImageInput = State(initialValue: profile.supportsImageInput)
    _supportsPDFInput = State(initialValue: profile.supportsPDFInput)
    _supportsAudioInput = State(initialValue: profile.supportsAudioInput)
    _supportsVideoInput = State(initialValue: profile.supportsVideoInput)
    _supportsImageOutput = State(initialValue: profile.supportsImageOutput)
    _supportsAudioOutput = State(initialValue: profile.supportsAudioOutput)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          section("标识") {
            fieldRow("模型 ID") {
              Text(profile.modelID)
                .font(.system(size: 14, design: .monospaced))
                .foregroundStyle(STVTheme.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("translation.modelDetail.id")
            }
            Divider().overlay(STVTheme.hairline)
            fieldRow("显示名称") {
              TextField("显示名称", text: $displayName)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier("translation.modelDetail.name")
            }
            Divider().overlay(STVTheme.hairline)
            fieldRow("服务商标签") {
              TextField("服务商", text: $providerName)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier("translation.modelDetail.provider")
            }
          }

          section("功能特性") {
            fieldRow("上下文窗口") {
              TextField(profile.defaultContextWindow > 0 ? String(profile.defaultContextWindow) : "目录值或手动填写", text: $contextWindow)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .accessibilityIdentifier("translation.modelDetail.contextWindow")
            }
            Divider().overlay(STVTheme.hairline)
            fieldRow("最大输出 Token 数") {
              TextField(profile.defaultMaxOutputTokens > 0 ? String(profile.defaultMaxOutputTokens) : "服务商默认", text: $maxOutputTokens)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .accessibilityIdentifier("translation.modelDetail.maxOutputTokens")
            }
            Divider().overlay(STVTheme.hairline)
            Toggle("深度思考", isOn: $supportsReasoning)
              .tint(STVTheme.accent)
              .accessibilityIdentifier("translation.modelDetail.reasoning")
            Text("开启后，翻译设置中的思考强度会应用到支持该参数的请求。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
          }
          Text("上下文窗口留空使用目录记录值，最大输出 Token 留空使用服务商默认值；这些是元数据，不会自动探测实际能力。")
            .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
            .padding(.horizontal, 16)
          if profile.upstreamDefaults != nil {
            Text("上游默认：上下文 \(profile.defaultContextWindow)，输出 \(profile.defaultMaxOutputTokens)；模型 ID \(profile.modelID)。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
              .padding(.horizontal, 16)
              .accessibilityIdentifier("translation.modelDetail.upstreamDefaults")
          }

          section("模型选择") {
            Toggle("隐藏", isOn: $isHidden)
              .tint(STVTheme.accent)
              .accessibilityIdentifier("translation.modelDetail.hidden")
            Text("隐藏的模型不会出现在文本、视觉或语音模型选择器中。服务商标签不改变实际请求地址。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
          }

          section("输入模态 · 元数据") {
            Toggle("图片输入", isOn: $supportsImageInput).tint(STVTheme.accent).accessibilityIdentifier("translation.modelDetail.imageInput")
            Divider().overlay(STVTheme.hairline)
            Toggle("PDF 输入", isOn: $supportsPDFInput).tint(STVTheme.accent).accessibilityIdentifier("translation.modelDetail.pdfInput")
            Divider().overlay(STVTheme.hairline)
            Toggle("音频输入", isOn: $supportsAudioInput).tint(STVTheme.accent).accessibilityIdentifier("translation.modelDetail.audioInput")
            Divider().overlay(STVTheme.hairline)
            Toggle("视频输入", isOn: $supportsVideoInput).tint(STVTheme.accent).accessibilityIdentifier("translation.modelDetail.videoInput")
            Text("文本输入始终启用。图片输入标记用于筛选视觉模型；标记来自目录或手动设置，不代表已经验证可用，也不会自动发起探测。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
          }

          section("输出模态 · 元数据") {
            Toggle("图片输出", isOn: $supportsImageOutput).tint(STVTheme.accent).accessibilityIdentifier("translation.modelDetail.imageOutput")
            Divider().overlay(STVTheme.hairline)
            Toggle("音频输出", isOn: $supportsAudioOutput).tint(STVTheme.accent).accessibilityIdentifier("translation.modelDetail.audioOutput")
            Text("音频输出标记用于筛选语音模型；这是能力元数据，不代表语音接口已验证可用。编辑标记不会触发生成请求，选择语音模型并主动听书后才会使用语音接口。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
          }

          if hasUpstreamChanges {
            Button(action: restoreDefaults) {
              Label("恢复默认", systemImage: "arrow.counterclockwise")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.red)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 48)
                .padding(.horizontal, 16)
            }
            .buttonStyle(PressScale(scale: 0.99))
            .liquidGlass(corner: 22, tone: .panel)
            .accessibilityIdentifier("translation.modelDetail.restoreDefaults")
            Text("恢复上游记录的实际上下文、输出上限与能力标记。")
              .font(.system(size: 12)).foregroundStyle(STVTheme.secondary).padding(.horizontal, 16)
          }

          Button {
            quickTestTask = Task { await quickTest() }
          } label: {
            HStack(spacing: 9) {
              Image(systemName: "bolt.badge.clock.fill")
              Text("快速测试")
              Spacer()
            }
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue)
            .frame(maxWidth: .infinity).frame(height: 48).padding(.horizontal, 16)
            .liquidGlass(corner: 22, tone: .panel)
          }
          .buttonStyle(PressScale(scale: 0.99))
          .translationProgressRing(progress: quickTestProgress, inset: 2, isActive: testing, shape: .roundedRectangle(22))
          .disabled(testing || modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .accessibilityIdentifier("translation.modelDetail.quickTest")
          Text("验证翻译、指令遵循及可测试模态，可能向所选服务发送多条小请求。未验证的能力会单独标明。")
            .font(.system(size: 12)).foregroundStyle(STVTheme.secondary).padding(.horizontal, 16)

          if let quickTestResult {
            section("测试结果") {
              ForEach(quickTestResult.checks) { check in
                HStack(alignment: .top, spacing: 8) {
                  Image(systemName: quickTestIcon(check.status))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(quickTestColor(check.status))
                    .frame(width: 18)
                  VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                      Text(check.title).font(.system(size: 13, weight: .medium)).foregroundStyle(STVTheme.text)
                      Spacer(minLength: 4)
                      Text(quickTestStatusTitle(check.status))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(quickTestColor(check.status))
                    }
                    if !check.detail.isEmpty {
                      Text(check.detail)
                        .font(.system(size: 11)).foregroundStyle(STVTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("translation.modelDetail.check.\(check.id)")
              }
              Text(quickTestResult.passed ? "必需检查已通过。" : "存在未通过的必需检查，请按条目排查。")
                .font(.system(size: 12)).foregroundStyle(STVTheme.secondary)
                .accessibilityIdentifier("translation.modelDetail.testSummary")
            }
          }
          if let quickTestError {
            Text(quickTestError)
              .font(.system(size: 12)).foregroundStyle(STVTheme.accentWarm)
              .textSelection(.enabled)
              .padding(.horizontal, 16)
              .accessibilityIdentifier("translation.modelDetail.testError")
          }
        }
        .padding(16)
      }
      .accessibilityIdentifier("translation.modelDetail.scroll")
      .background(STVTheme.bg.ignoresSafeArea())
      .onDisappear {
        quickTestTask?.cancel()
        quickTestTask = nil
        quickTestGeneration = UUID()
        testing = false
        quickTestProgress = nil
      }
      .navigationTitle("模型详情")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            let updated = makeProfile()
            onSave(updated)
            dismiss()
          }
          .fontWeight(.semibold)
          .disabled(modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .accessibilityIdentifier("translation.modelDetail.save")
        }
      }
    }
  }

  private func makeProfile() -> NovelTranslationModelProfile {
    NovelTranslationModelProfile(
      identifier: profile.identifier,
      modelID: profile.modelID,
      displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
      providerName: providerName.trimmingCharacters(in: .whitespacesAndNewlines),
      contextWindow: max(0, Int(contextWindow) ?? 0),
      maxOutputTokens: max(0, Int(maxOutputTokens) ?? 0),
      supportsReasoning: supportsReasoning,
      isHidden: isHidden,
      supportsImageInput: supportsImageInput,
      supportsPDFInput: supportsPDFInput,
      supportsAudioInput: supportsAudioInput,
      supportsVideoInput: supportsVideoInput,
      supportsImageOutput: supportsImageOutput,
      supportsAudioOutput: supportsAudioOutput,
      upstreamDefaults: profile.upstreamDefaults
    )
  }

  private func restoreDefaults() {
    let defaults: NovelTranslationModelProfile = profile.restoredDefaults()
    modelID = profile.modelID
    displayName = defaults.displayName
    providerName = defaults.providerName
    contextWindow = defaults.effectiveContextWindow == 0 ? "" : String(defaults.effectiveContextWindow)
    maxOutputTokens = defaults.effectiveMaxOutputTokens == 0 ? "" : String(defaults.effectiveMaxOutputTokens)
    supportsReasoning = defaults.supportsReasoning
    isHidden = defaults.isHidden
    supportsImageInput = defaults.supportsImageInput
    supportsPDFInput = defaults.supportsPDFInput
    supportsAudioInput = defaults.supportsAudioInput
    supportsVideoInput = defaults.supportsVideoInput
    supportsImageOutput = defaults.supportsImageOutput
    supportsAudioOutput = defaults.supportsAudioOutput
  }

  @MainActor
  private func quickTest() async {
    guard !testing else { return }
    let token: UUID = UUID()
    quickTestGeneration = token
    testing = true
    quickTestProgress = nil
    defer {
      if quickTestGeneration == token {
        testing = false
        quickTestProgress = nil
        quickTestTask = nil
      }
    }
    quickTestResult = nil
    quickTestError = nil
    var testProfile: NovelTranslationModelProfile = makeProfile()
    testProfile.isHidden = false
    var testConfiguration: NovelTranslationConfiguration = configuration
    testConfiguration.models = [testProfile]
    testConfiguration.model = testProfile.modelID
    testConfiguration.normalizeModels()
    do {
      let result: NovelTranslationQuickTestResult = try await NovelTranslationClient(config: testConfiguration, key: key, authorizationHeader: authorizationHeader).quickTest(progress: { (completed: Int, total: Int) -> Void in
        Task { @MainActor in
          guard testing, quickTestGeneration == token, total > 0 else { return }
          quickTestProgress = max(quickTestProgress ?? 0, min(1, max(0, Double(completed) / Double(total))))
        }
      })
      try Task.checkCancellation()
      guard quickTestGeneration == token else { return }
      quickTestResult = result
    } catch is CancellationError {
    } catch {
      guard quickTestGeneration == token else { return }
      quickTestError = "测试失败：\(error.localizedDescription)"
    }
  }

  private var hasUpstreamChanges: Bool {
    makeProfile().hasModifiedUpstreamDefaults
  }

  private func quickTestStatusTitle(_ status: NovelTranslationQuickTestStatus) -> String {
    switch status {
    case .passed: return "通过"
    case .failed: return "失败"
    case .unsupported: return "不支持"
    case .notTested: return "未测试"
    }
  }

  private func quickTestIcon(_ status: NovelTranslationQuickTestStatus) -> String {
    switch status {
    case .passed: return "checkmark.circle.fill"
    case .failed: return "xmark.circle.fill"
    case .unsupported: return "minus.circle"
    case .notTested: return "questionmark.circle"
    }
  }

  private func quickTestColor(_ status: NovelTranslationQuickTestStatus) -> Color {
    switch status {
    case .passed: return STVTheme.accent
    case .failed: return STVTheme.accentWarm
    case .unsupported, .notTested: return STVTheme.secondary
    }
  }

  private func fieldRow<Field: View>(_ title: String, @ViewBuilder field: () -> Field) -> some View {
    HStack(spacing: 12) {
      Text(title).font(.system(size: 14)).foregroundStyle(STVTheme.secondary)
      Spacer(minLength: 8)
      field().font(.system(size: 14, weight: .medium)).foregroundStyle(STVTheme.text)
    }
    .frame(minHeight: 40)
  }

  private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(STVTheme.text)
      VStack(alignment: .leading, spacing: 12) {
        content()
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .liquidGlass(corner: 22, tone: .panel)
    }
  }
}
