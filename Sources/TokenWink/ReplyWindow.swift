import Cocoa
import Core
import SwiftUI
import UniformTypeIdentifiers

extension Store {
  func resolveExport(pinned: String?, window: WindowFocus?,
    completion: @escaping @MainActor (Record?, String?) -> Void)
  {
    let sample = Date()
    sessionQueue.async(qos: .userInitiated) {
      let chat = self.catalog.exportRecord(pinned: pinned) {
        guard let window else { return nil }
        return self.routes.poll(focus: window, home: Store.home, observedAt: sample)
      }
      let title = chat.flatMap { self.catalog.titles[$0.id] }
      DispatchQueue.main.async { completion(chat, title) }
    }
  }
}

extension Monitor {
  @MainActor private func exportFocus() -> WindowFocus? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first else { return nil }
    var probe = WindowProbe()
    _ = probe.target(Int(app.processIdentifier))
    return probe.snapshot.focus
  }

  @MainActor @objc func openExport(_ sender: NSMenuItem) {
    guard !tracking.paused else { return }
    let fixed = pin
    let window = fixed == nil ? exportFocus() : nil
    store.resolveExport(pinned: fixed, window: window) { [weak self] chat, title in
      guard let self, !self.tracking.paused, self.pin == fixed else { return }
      guard let chat, fixed != nil || self.exportFocus() == window else {
        self.notice(tr("暂时无法确认导出的对话", "Couldn’t confirm the chat to export"),
          tr("请在 Codex 中打开目标对话，或在「会话」中选定并锁定后重试。",
             "Open the chat in Codex or pin it in the Chat menu, then try again."))
        return
      }
      self.presentExport(chat, title: title)
    }
  }

  @MainActor private func presentExport(_ chat: Record, title: String?) {
    func place(_ window: NSWindow) {
      guard panel.isVisible, NSScreen.screens.count > 1, let screen = stripScreen else { return }
      if window.screen != screen || !window.isVisible {
        window.setFrameOrigin(DisplayLayout.centered(window.frame.size, on: screen.visibleFrame).origin)
      }
    }
    if let open = exportWindow, open.file != chat.url || open.saved != nil, !open.saving,
      open.window.attachedSheet == nil
    {
      open.window.close()
    }
    if let open = exportWindow {
      if !open.saving && open.window.attachedSheet == nil && open.latest && open.saved == nil
        && open.preview == nil
      {
        open.reload()
      }
      if open.window.isMiniaturized { open.window.deminiaturize(nil) }
      place(open.window)
      open.window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    let dialog = ReplyWindow(file: chat.url, title: title ?? String(chat.id.suffix(10)))
    dialog.onClose = { [weak self] in self?.exportWindow = nil }
    exportWindow = dialog
    dialog.window.center()
    place(dialog.window)
    dialog.window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
}

@MainActor
final class ReplyWindow: NSObject, NSWindowDelegate, ObservableObject {
  nonisolated static var exportTitle: String { tr("导出对话内容", "Export conversation") }

  let window = NSWindow(
    contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
    backing: .buffered, defer: false)
  let file: URL
  let title: String
  var onClose: (() -> Void)?
  @Published var transcript: Transcript?
  @Published var errorText: String?
  @Published var saving = false
  @Published var saved: URL?
  @Published var status = ""
  @Published var fraction: Double?
  @Published var writing = false
  var latest = true
  private(set) var partial: Transcript?
  @Published private(set) var preview: ExportFile?
  private var cached: ExportFile?
  private(set) var preparingPreview = false

  func back() { preview = nil }
  func invalidatePreview() {
    cached = nil
    preview = nil
  }

  func cancel() {
    guard saving, !writing else { return }
    job?.cancel()
    status = tr("正在取消…", "Cancelling…")
  }

  private var job: Task<Void, Never>?

  init(file: URL, title: String) {
    self.file = file
    self.title = title
    super.init()
    window.title = Self.exportTitle
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(rootView: ReplyPicker(model: self))
    window.contentMinSize = NSSize(width: 548, height: 452)
    window.setContentSize(window.contentMinSize)
    reload()
  }

  func changeScope(latest: Bool) {
    self.latest = latest
    if !latest, let transcript, transcript.isPartial {
      reload(expanding: transcript)
    } else if latest, let partial {
      job?.cancel()
      errorText = nil
      transcript = partial
      self.partial = nil
    }
  }

  func reload(expanding partial: Transcript? = nil) {
    job?.cancel()
    invalidatePreview()
    self.partial = partial
    transcript = nil
    errorText = nil
    let file = self.file
    let root = Store.home.appendingPathComponent("sessions")
    job = Task { [weak self] in
      let reader = Task.detached(priority: .userInitiated) {
        if let partial { return try partial.expanded(file, root: root) }
        return try Transcript.latest(file, root: root)
      }
      do {
        let result = try await withTaskCancellationHandler {
          try await reader.value
        } onCancel: {
          reader.cancel()
        }
        try Task.checkCancellation()
        self?.partial = nil
        self?.transcript = result
      } catch  where Task.isCancelled {
        return
      } catch Transcript.Failure.ambiguousBranch {
        self?.errorText = tr("无法确认分叉位置，已停止导出。", "Cannot verify the fork point. Export stopped.")
      } catch Transcript.Failure.tooLarge {
        self?.errorText = tr("记录过大，无法完整导出。", "The log exceeds the safe export size.")
      } catch {
        self?.errorText = tr(
          "会话记录不完整或无法读取，请重新打开会话后再试。",
          "Incomplete or unavailable history. Reopen the chat and try again.")
      }
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool { !writing }

  func windowWillClose(_ notification: Notification) {
    job?.cancel()
    invalidatePreview()
    window.contentViewController = nil
    onClose?()
  }

  func showPreview(_ rows: [Reply], questions: Bool, format: ExportFormat) {
    guard !saving, !rows.isEmpty, window.attachedSheet == nil else { return }
    let key = ExportFile.Key(rows, questions, format)
    if let cached, cached.key == key {
      preview = cached
      return
    }
    generate(rows, key: key, destination: nil)
  }

  func save(_ rows: [Reply], questions: Bool, format: ExportFormat) {
    guard !rows.isEmpty else { return }
    let key = ExportFile.Key(rows, questions, format)
    chooseDestination(format) { [weak self] url in
      guard let self else { return }
      if let cached = self.cached, cached.key == key {
        self.write(cached, to: url)
      } else {
        self.generate(rows, key: key, destination: url)
      }
    }
  }

  func savePreview(_ file: ExportFile) {
    guard preview === file else { return }
    chooseDestination(file.key.format) { [weak self] url in self?.write(file, to: url) }
  }

  private func chooseDestination(_ format: ExportFormat, save: @escaping (URL) -> Void) {
    guard !saving, window.attachedSheet == nil else { return }
    let panel = NSSavePanel()
    let name = String(title.prefix(70)).components(
      separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)
    ).joined(separator: "-")
    panel.nameFieldStringValue = "TokenWink · " + name + "." + format.rawValue
    if let type = UTType(filenameExtension: format.rawValue) { panel.allowedContentTypes = [type] }
    panel.canCreateDirectories = true
    panel.beginSheetModal(for: window) { response in
      if response == .OK, let url = panel.url { save(url) }
    }
  }

  private func generate(_ rows: [Reply], key: ExportFile.Key, destination: URL?) {
    invalidatePreview()
    preparingPreview = destination == nil
    fraction = nil
    status = tr("正在准备 \(rows.count) 条回复…", "Preparing \(rows.count) replies…")
    saving = true
    let format = key.format
    job = Task { [weak self] in
      guard let self else { return }
      do {
        try Task.checkCancellation()
        let bytes = try await ReplyRenderer.render(
          rows, questions: key.questions, format: format,
          preparing: { done, total in
            self.status = tr(
              "正在排版 · \(done) / \(total) 条回复", "Formatting · \(done) / \(total) replies")
          },
          progress: {
            done, total in
            guard !Task.isCancelled else { return }
            self.fraction = Double(done) / Double(total)
            self.status =
              format == .pdf
              ? tr("正在生成 PDF · \(done) / \(total) 页", "Creating PDF · \(done) / \(total) pages")
              : tr("正在生成长图 · \(100 * done / total)%", "Creating image · \(100 * done / total)%")
          })
        try Task.checkCancellation()
        let file = ExportFile(key: key, bytes: bytes)
        if let destination {
          self.write(file, to: destination)
        } else {
          self.cached = file
          self.preview = file
          self.saving = false
        }
      } catch {
        self.saving = false
        guard !Task.isCancelled else { return }
        await self.showError(error)
      }
    }
  }

  private func write(_ file: ExportFile, to url: URL) {
    writing = true
    preparingPreview = false
    fraction = nil
    status = tr("正在保存文件…", "Saving file…")
    saving = true
    job = Task { [weak self] in
      guard let self else { return }
      do {
        try await Task.detached(priority: .userInitiated) {
          try file.save(to: url)
        }.value
        self.invalidatePreview()
        self.saved = url
        self.saving = false
        self.writing = false
      } catch {
        self.writing = false
        self.saving = false
        await self.showError(error)
      }
    }
  }

  private func showError(_ error: Error) async {
    let alert = NSAlert()
    alert.messageText =
      preparingPreview ? tr("未能预览", "Preview failed") : tr("未能导出", "Export failed")
    if case ReplyRenderer.Failure.imageTooLarge = error {
      alert.informativeText = tr(
        "长图过大，请减少所选回复或改用 PDF。", "Image too large. Select fewer replies or use PDF.")
    } else if case ReplyRenderer.Failure.tooWide = error {
      alert.informativeText = tr(
        "内容超出页面宽度，请改用 Markdown 或 HTML。", "Content exceeds the page width. Choose Markdown or HTML.")
    } else {
      alert.informativeText = tr(
        "请检查保存位置，或尝试导出为 Markdown。", "Check the save location or try Markdown.")
    }
    _ = await alert.beginSheetModal(for: window)
  }
}

private struct ReplyPicker: View {
  @ObservedObject var model: ReplyWindow
  enum Scope { case latest, selected }
  @State private var scope = Scope.latest
  @State private var selection = Set<Int>()
  @State private var format = ExportFormat.pdf
  @AppStorage("exportIncludeQuestions", store: defaults) private var questions = false
  @State private var query = ""
  @State private var results = [Reply]()
  @State private var lastQuery = ""
  @State private var expanded: Int?

  private var rows: [Reply] { model.transcript?.replies ?? [] }
  private var chosen: [Reply] {
    switch scope {
    case .latest: return Array(rows.suffix(1))
    case .selected: return rows.filter { selection.contains($0.id) }
    }
  }
  private var branch: Bool { model.transcript?.branch == true }

  private var searching: Bool { !query.isEmpty && lastQuery != query }

  private func search() async {
    let text = query
    guard !text.isEmpty else {
      results = []
      lastQuery = ""
      return
    }
    guard text != lastQuery else { return }
    do {
      try await Task.sleep(nanoseconds: 140_000_000)
      let source = rows
      let worker = Task.detached(priority: .userInitiated) {
        try source.filter {
          try Task.checkCancellation()
          return $0.answer.localizedCaseInsensitiveContains(text)
            || $0.question.localizedCaseInsensitiveContains(text)
        }
      }
      let found = try await withTaskCancellationHandler {
        try await worker.value
      } onCancel: {
        worker.cancel()
      }
      try Task.checkCancellation()
      results = found
      lastQuery = text
    } catch { /* Superseded by a new query or a closed picker. */  }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        Image(systemName: branch ? "arrow.triangle.branch" : "bubble.left.and.bubble.right")
          .font(.system(size: 16, weight: .medium)).foregroundStyle(Color.accentColor)
          .frame(width: 34, height: 34)
          .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: model.title).font(.headline).lineLimit(1).truncationMode(.middle).help(
            model.title)
          if model.transcript?.isPartial == true {
            Text(branch ? tr("分叉后的最新回复", "Latest reply after fork")
                        : tr("最近完成的回复", "Last completed reply"))
              .font(.caption).foregroundStyle(.secondary)
          } else if !rows.isEmpty {
            let count = tr(
              "\(rows.count) 条回复", rows.count == 1 ? "1 reply" : "\(rows.count) replies")
            Text(branch ? count + tr(" · 仅分叉后", " · After fork only") : count)
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        Spacer()
        if !model.saving && model.saved == nil && model.preview == nil { scopePicker }
        if !model.saving, let file = model.preview {
          Label(file.key.format.title, systemImage: file.key.format.symbol).foregroundStyle(
            .secondary)
        }
      }
      if model.saving || model.saved != nil {
        result
      } else if let file = model.preview {
        ReplyPreview(file: file)
        HStack {
          Button {
            model.back()
          } label: {
            Label(tr("返回", "Back"), systemImage: "chevron.left")
          }.keyboardShortcut(.cancelAction)
          Spacer()
          let count = file.key.ids.count
          Text(
            tr("\(count) 条回复", count == 1 ? "1 reply" : "\(count) replies")
              + (file.key.questions ? tr(" · 含提问", " · With questions") : "") + " · "
              + ByteCountFormatter.string(fromByteCount: Int64(file.bytes.count), countStyle: .file)
          )
          .font(.callout).foregroundStyle(.secondary)
          Spacer()
          Button(tr("导出…", "Export…")) { model.savePreview(file) }.keyboardShortcut(.defaultAction)
        }
      } else {
        let visible = query.isEmpty ? rows : results
        let picked = chosen
        if scope == .selected && !rows.isEmpty {
          HStack(spacing: 10) {

            if rows.count > 8 {
              HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("搜索提问或回复", "Search questions and replies"), text: $query)
                  .textFieldStyle(.plain)
                  .task(id: query) { await search() }
                if !query.isEmpty {
                  Button {
                    query = ""
                  } label: {
                    Image(systemName: "xmark.circle.fill")
                  }
                  .buttonStyle(.plain).foregroundStyle(.secondary)
                  .accessibilityLabel(tr("清空搜索", "Clear search"))
                }
              }.padding(.horizontal, 9).frame(height: 27)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
            } else {
              Text(tr("按对话顺序导出", "Exports in chronological order")).foregroundStyle(.secondary)
              Spacer()
            }
            let ids = Set(visible.map(\.id))
            let all = !ids.isEmpty && ids.isSubset(of: selection)
            Button(
              all
                ? (query.isEmpty ? tr("取消全选", "Deselect all") : tr("取消选中结果", "Clear matches"))
                : (query.isEmpty ? tr("全选", "Select all") : tr("全选结果", "Select matches"))
            ) {
              if all { selection.subtract(ids) } else { selection.formUnion(ids) }
            }.buttonStyle(.link).disabled(ids.isEmpty || searching)
          }
        }
        content(visible)
          .disabled(searching && scope == .selected)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
          .clipShape(RoundedRectangle(cornerRadius: 9))
          .overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.1)))
        HStack(spacing: 8) {
          Image(systemName: format.symbol).foregroundStyle(.secondary).frame(width: 16)
          Picker(tr("格式", "Format"), selection: $format) {
            ForEach(ExportFormat.allCases, id: \.self) { f in Text(f.title).tag(f) }
          }.labelsHidden().frame(width: 164, alignment: .leading)
          Spacer()
          Toggle(tr("包含我的提问", "Include my questions"), isOn: $questions)
            .toggleStyle(.checkbox).help(tr("下次导出沿用此选择", "Remembered for future exports"))
        }.disabled(rows.isEmpty || model.saving)
        Divider()
        HStack {
          let hidden =
            query.isEmpty ? 0 : picked.count - visible.filter { selection.contains($0.id) }.count
          Text(
            hidden > 0 && !searching
              ? tr(
                "已选 \(picked.count) 条（含筛选外 \(hidden) 条）",
                "\(picked.count) selected (\(hidden) hidden)")
              : tr("已选 \(picked.count) 条", "\(picked.count) selected")
          )
          .foregroundStyle(.secondary).monospacedDigit()
          if hidden == 0 && format == .pdf && picked.count >= 50 {
            Text(tr("· 长对话用 HTML 导出更快", "· HTML is faster for long chats")).foregroundStyle(
              .secondary
            ).font(.caption)
          } else if hidden == 0 && format != .md
            && picked.contains(where: {
              $0.answer.contains("![") || (questions && $0.question.contains("!["))
            })
          {
            Text(tr("· 图片仅保留说明", "· Image descriptions only")).foregroundStyle(.secondary).font(
              .caption)
          } else if hidden == 0 && picked.count > 1 {
            Text(tr("· 按对话顺序导出", "· Oldest first")).foregroundStyle(.secondary).font(.caption)
          }
          Spacer()
          Button(tr("预览", "Preview")) {
            model.showPreview(picked, questions: questions, format: format)
          }.disabled(picked.isEmpty || searching)
          Button(tr("取消", "Cancel")) { model.window.close() }.keyboardShortcut(.cancelAction)
          Button(tr("导出…", "Export…")) { model.save(picked, questions: questions, format: format) }
            .keyboardShortcut(.defaultAction).disabled(picked.isEmpty || searching)
        }
      }
    }
    .onChange(of: selection) { _ in model.invalidatePreview() }
    .onChange(of: model.transcript == nil) { loading in
      if loading {
        selection = []
        expanded = nil
        results = []
        lastQuery = ""
      }
    }
    .onChange(of: scope) { _ in model.invalidatePreview() }
    .onChange(of: format) { _ in model.invalidatePreview() }
    .onChange(of: questions) { _ in model.invalidatePreview() }
    .padding(20)
    .frame(minWidth: 548, idealWidth: 548, minHeight: 452, idealHeight: 452)
    .background(Color(nsColor: .windowBackgroundColor))
  }

  private var scopePicker: some View {
    Picker(
      tr("导出范围", "Export scope"),
      selection: Binding(
        get: { scope },
        set: {
          query = ""
          scope = $0
          model.changeScope(latest: $0 == .latest)
        })
    ) {
      Text(tr("最新回复", "Latest reply")).tag(Scope.latest)
      Text(tr("选择回复", "Select replies")).tag(Scope.selected)
    }.labelsHidden().pickerStyle(.segmented)
      .disabled(rows.isEmpty && model.partial == nil).fixedSize()

  }

  private var result: some View {
    VStack(spacing: 16) {
      Spacer()
      if let url = model.saved {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 36)).foregroundStyle(.green)
        Text(tr("导出成功", "Export complete")).font(.title3.bold())
        Text(verbatim: url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
          .truncationMode(.middle)
        Button(tr("在 Finder 中显示", "Show in Finder")) {
          NSWorkspace.shared.activateFileViewerSelecting([url])
          model.window.close()
        }
      } else {
        Image(systemName: format.symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(
          Color.accentColor)
        Text(model.status).font(.headline).monospacedDigit()
        ProgressView(value: model.fraction).progressViewStyle(.linear).frame(width: 300)
        Text(tr("可以切回 Codex 继续工作", "You can keep working in Codex")).foregroundStyle(.secondary)
      }
      Spacer()
      Divider()
      HStack {
        Spacer()
        if model.saved != nil {
          Button(tr("完成", "Done")) { model.window.close() }.keyboardShortcut(.defaultAction)
        } else {
          Button(
            model.preparingPreview ? tr("取消预览", "Cancel preview") : tr("取消导出", "Cancel export")
          ) { model.cancel() }.disabled(model.writing)
            .keyboardShortcut(.cancelAction)
        }
      }
    }.frame(maxWidth: .infinity)
  }

  @ViewBuilder private func content(_ matches: [Reply]) -> some View {
    if let error = model.errorText {
      Text(error).foregroundStyle(.secondary).padding()
    } else if model.transcript == nil {
      ProgressView(tr("正在读取会话…", "Reading chat…")).controlSize(.small)
    } else if rows.isEmpty {
      Text(tr("还没有已完成的回复", "No completed replies yet")).foregroundStyle(.secondary)
    } else if searching && scope == .selected {
      ProgressView().controlSize(.small)
    } else if scope == .latest, let reply = rows.last {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Text(tr("原文预览", "Source preview")).fontWeight(.medium)
            Spacer()
            Text(localTime(reply.timestamp)).monospacedDigit()
          }.font(.caption).foregroundStyle(.secondary)
          rawPreview(reply)
        }.padding(16)
      }
    } else {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if matches.isEmpty {
            Text(tr("没有匹配的回复", "No matching replies")).foregroundStyle(.secondary).padding()
          }
          ForEach(matches.reversed()) { row in
            HStack(alignment: .top, spacing: 10) {
              Toggle(
                "",
                isOn: Binding(
                  get: { selection.contains(row.id) },
                  set: { checked in
                    if checked { selection.insert(row.id) } else { selection.remove(row.id) }
                  })
              ).labelsHidden().toggleStyle(.checkbox)
                .accessibilityLabel(String(row.answer.prefix(80)))
              VStack(alignment: .leading, spacing: 4) {
                Text("#\(row.id+1)   " + localTime(row.timestamp))
                  .font(.caption).foregroundStyle(.secondary)
                if expanded == row.id {
                  rawPreview(row)
                } else {
                  if questions && !row.question.isEmpty {
                    Text(verbatim: snippet(row.question)).foregroundStyle(Color.accentColor)
                      .lineLimit(1)
                  }
                  Text(verbatim: snippet(row.answer, trimHeading: true)).lineLimit(2).lineSpacing(2)
                }
              }.frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                  if !selection.insert(row.id).inserted {
                    selection.remove(row.id)
                  }
                }
              Button {
                expanded = expanded == row.id ? nil : row.id
              } label: {
                Image(systemName: expanded == row.id ? "chevron.up" : "chevron.down")
                  .frame(width: 20, height: 20)
              }.buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(
                  expanded == row.id ? tr("收起", "Collapse") : tr("展开原文", "Show original")
                )
                .help(expanded == row.id ? tr("收起", "Collapse") : tr("展开原文", "Show original"))
            }.padding(.horizontal, 14).padding(.vertical, 11)
              .background(
                selection.contains(row.id) ? Color.accentColor.opacity(0.07) : Color.clear)
            if row.id != 0 { Divider().padding(.leading, 14) }
          }
        }
      }
    }
  }

  private func rawPreview(_ row: Reply) -> some View {
    let text = row.answer
    let preview = text.prefix(12000)
    return VStack(alignment: .leading, spacing: 10) {
      if questions && !row.question.isEmpty {
        let prompt = row.question.prefix(1600)
        VStack(alignment: .leading, spacing: 5) {
          Text(tr("我的提问", "My question")).font(.caption.bold()).foregroundStyle(Color.accentColor)
          Text(verbatim: String(prompt)).textSelection(.enabled).lineSpacing(3)
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.accentColor.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
        Text(tr("回复", "Reply")).font(.caption.bold()).foregroundStyle(.secondary)
      }
      Text(verbatim: String(preview)).textSelection(.enabled).lineSpacing(4)
      if preview.endIndex != text.endIndex
        || (questions && row.question.prefix(1600).endIndex != row.question.endIndex)
      {
        Text(tr("预览已截短，导出时包含全文。", "Preview shortened. The full text will be exported."))
          .font(.caption).foregroundStyle(.secondary)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func localTime(_ value: String) -> String {
    let date =
      (try? Date(value, strategy: .iso8601.time(includingFractionalSeconds: true)))
      ?? (try? Date(value, strategy: .iso8601))
    return date?.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened)
        .locale(Locale(identifier: useEnglish ? "en_US" : "zh_CN"))) ?? value
  }

  private func snippet(_ text: String, trimHeading: Bool = false) -> String {
    var words = text.prefix(240).split(whereSeparator: { $0.isWhitespace })
    if trimHeading, words.count > 1, let first = words.first, first.count <= 6,
      first.allSatisfy({ $0 == "#" })
    {
      words.removeFirst()
    }
    return words.joined(separator: " ")
  }
}

extension ExportFormat {
  fileprivate var symbol: String {
    switch self {
    case .pdf: return "doc.richtext"
    case .md: return "textformat"
    case .png: return "photo"
    case .html: return "globe"
    case .txt: return "doc.plaintext"
    }
  }
}
