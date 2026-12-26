import SwiftUI
import AppKit

private func chooseFolder(_ message: String, canCreate: Bool = true) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = canCreate
    panel.message = message
    panel.prompt = tr("Вибрати", "Choose")
    return panel.runModal() == .OK ? panel.url : nil
}

private struct FolderField: View {
    let title: String
    @Binding var url: URL?
    var optional = false

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(url?.path ?? (optional ? tr("не використовується", "not used") : tr("не вибрано", "not selected")))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(url == nil ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if optional, url != nil {
                    Button { url = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Button(tr("Вибрати…", "Choose…")) {
                    if let u = chooseFolder(title) { url = u }
                }
            }
        }
    }
}

// MARK: - Імпорт з карти пам'яті

struct IngestView: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss

    @LocalState var source: URL? = nil
    @LocalState var primary: URL? = UserDefaults.standard.string(forKey: "ingest.primary").map { URL(fileURLWithPath: $0) }
    @LocalState var backup: URL? = UserDefaults.standard.string(forKey: "ingest.backup").map { URL(fileURLWithPath: $0) }
    @AppStorage("ingest.folderTemplate") private var folderTemplate = "{yyyy}-{MM}-{dd}"
    @AppStorage("ingest.nameTemplate") private var nameTemplate = "{name}"
    @AppStorage("ingest.skipDuplicates") private var skipDuplicates = true
    @AppStorage("ingest.creator") private var creator = ""
    @AppStorage("ingest.copyright") private var copyright = ""
    @AppStorage("ingest.openAfter") private var openAfter = true
    @LocalState var types: IngestTypes = .all
    @LocalState var startSeq = 1
    @LocalState var running = false
    @LocalState var progress: Double = 0
    @LocalState var progressText = ""

    private var example: String {
        let d = Date()
        let folder = FileOps.render(folderTemplate, date: d, name: "IMG_1234", seq: startSeq)
        let name = FileOps.render(nameTemplate, date: d, name: "IMG_1234", seq: startSeq)
        return (folder.isEmpty ? "" : folder + "/") + (name.isEmpty ? "IMG_1234" : name) + ".CR3"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("Імпорт фото", "Import Photos")).font(.title2.bold()).padding([.top, .horizontal], 20)
            Text(tr("Копіювання з карти пам'яті або іншої папки, з упорядкуванням за датою зйомки", "Copy from a memory card or folder, organized by capture date"))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)

            Form {
                Section(tr("Звідки й куди", "Source & Destination")) {
                    HStack {
                        FolderField(title: tr("Джерело (карта)", "Source (Card)"), url: $source)
                        Menu(tr("Диски", "Drives")) {
                            ForEach(mountedVolumes(), id: \.self) { v in
                                Button(v.lastPathComponent) { source = v }
                            }
                        }
                        .fixedSize()
                    }
                    FolderField(title: tr("Основна папка", "Primary Folder"), url: $primary)
                    FolderField(title: tr("Резервна копія", "Backup Folder"), url: $backup, optional: true)
                }
                Section(tr("Структура", "Structure")) {
                    TextField(tr("Підпапка", "Subfolder"), text: $folderTemplate)
                    TextField(tr("Ім'я файлу", "File Name"), text: $nameTemplate)
                    Stepper(tr("Початковий номер {seq}: \(startSeq)", "Starting sequence {seq}: \(startSeq)"), value: $startSeq, in: 0...99999)
                    Text(tr("Шаблони: {yyyy} {yy} {MM} {dd} {HH} {mm} {ss} {name} {seq}\nПриклад: \(example)", "Tokens: {yyyy} {yy} {MM} {dd} {HH} {mm} {ss} {name} {seq}\nExample: \(example)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section(tr("Параметри", "Options")) {
                    Picker(tr("Файли", "Files"), selection: $types) {
                        ForEach(IngestTypes.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle(tr("Пропускати вже скопійовані (те саме ім'я й розмір)", "Skip existing files (same name & size)"), isOn: $skipDuplicates)
                    Toggle(tr("Відкрити папку після імпорту", "Open folder after import"), isOn: $openAfter)
                    TextField(tr("Автор (dc:creator)", "Creator (dc:creator)"), text: $creator)
                    TextField(tr("Копірайт", "Copyright"), text: $copyright, prompt: Text(tr("© 2026 Ім'я Прізвище", "© 2026 Your Name")))
                }
            }
            .formStyle(.grouped)
            .disabled(running)

            if running {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        ProgressView(value: progress)
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.callout.monospacedDigit().weight(.semibold))
                    }
                    Text(progressText).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
            }

            HStack {
                Spacer()
                Button(tr("Скасувати", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(running)
                Button(tr("Імпортувати", "Import")) { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(running || source == nil || primary == nil)
            }
            .padding(20)
        }
        .frame(width: 620, height: 680)
        .onAppear {
            if source == nil { source = mountedVolumes().first { hasDCIM($0) } }
        }
    }

    private func mountedVolumes() -> [URL] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsRemovableKey],
                                                         options: [.skipHiddenVolumes]) ?? []
        return urls.filter { $0.path.hasPrefix("/Volumes/") }
    }

    private func hasDCIM(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("DCIM").path)
    }

    private func start() {
        guard let source, let primary else { return }
        UserDefaults.standard.set(primary.path, forKey: "ingest.primary")
        UserDefaults.standard.set(backup?.path, forKey: "ingest.backup")
        let settings = IngestSettings(source: source, primary: primary, backup: backup,
                                      folderTemplate: folderTemplate, nameTemplate: nameTemplate,
                                      startSequence: startSeq, skipDuplicates: skipDuplicates,
                                      onlyTypes: types, creator: creator, copyright: copyright)
        running = true
        progress = 0
        progressText = tr("Підготовка…", "Preparing…")
        let tracker = IngestTracker()
        let progressBinding = $progress
        let textBinding = $progressText
        tracker.onChange = { done, total in
            progressBinding.wrappedValue = total > 0 ? Double(done) / Double(total) : 1
            textBinding.wrappedValue = tr("Скопійовано \(done) з \(total)", "Copied \(done) of \(total)")
        }
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                FileOps.ingest(settings) { done, total in
                    tracker.report(done, total)
                }
            }.value
            running = false
            var msg = tr("Імпортовано: \(result.copied)", "Imported: \(result.copied)")
            if result.skipped > 0 { msg += tr(", пропущено дублікатів: \(result.skipped)", ", skipped duplicates: \(result.skipped)") }
            if result.failed > 0 { msg += tr(", помилок: \(result.failed)", ", failed: \(result.failed)") }
            if result.backupFailed > 0 { msg += tr(", помилок резервної копії: \(result.backupFailed)", ", backup failed: \(result.backupFailed)") }
            lib.flash(msg)
            dismiss()
            if openAfter {
                let folder = result.firstFolder ?? primary
                lib.open(folder: folder)
            }
        }
    }
}

// MARK: - Експорт

struct ExportView: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    var isEmbedded = false

    @AppStorage("export.format") private var formatRaw = ExportFormat.jpeg.rawValue
    @AppStorage("export.maxPixel") private var maxPixel = 2048
    @AppStorage("export.quality") private var quality = 0.85
    @LocalState var taggedOnly = false
    @LocalState var dest: URL? = UserDefaults.standard.string(forKey: "export.dest").map { URL(fileURLWithPath: $0) }

    private var format: ExportFormat { ExportFormat(rawValue: formatRaw) ?? .jpeg }
    private var rawList: [PhotoItem] { taggedOnly ? lib.items.filter { $0.ann.tagged } : lib.targetItems }
    private var list: [PhotoItem] { rawList.filter { !$0.isVideo } }
    private var skippedVideos: Int { rawList.count - list.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("Експорт / Конвертер", "Export / Convert")).font(.title2.bold()).padding([.top, .horizontal], 20)
            Form {
                Picker(tr("Що експортувати", "Source"), selection: $taggedOnly) {
                    Text(tr("Вибрані (\(lib.targetItems.filter { !$0.isVideo }.count))", "Selected (\(lib.targetItems.filter { !$0.isVideo }.count))")).tag(false)
                    Text(tr("Позначені (\(lib.items.filter { $0.ann.tagged && !$0.isVideo }.count))", "Tagged (\(lib.items.filter { $0.ann.tagged && !$0.isVideo }.count))")).tag(true)
                }
                .pickerStyle(.radioGroup)
                Picker(tr("Формат", "Format"), selection: $formatRaw) {
                    ForEach(ExportFormat.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker(tr("Довша сторона", "Long Edge"), selection: $maxPixel) {
                    Text(tr("Оригінал", "Original")).tag(0)
                    Text("6000 px").tag(6000)
                    Text("4096 px").tag(4096)
                    Text("3000 px").tag(3000)
                    Text("2048 px").tag(2048)
                    Text("1600 px").tag(1600)
                    Text("1080 px").tag(1080)
                }
                if format.lossy {
                    LabeledContent(tr("Якість: \(Int(quality * 100))%", "Quality: \(Int(quality * 100))%")) {
                        Slider(value: $quality, in: 0.4...1.0)
                    }
                }
                FolderField(title: tr("Папка призначення", "Destination Folder"), url: $dest)
                Text(tr("EXIF, GPS, поворот, підпис, ключові слова, автор, копірайт і рейтинг будуть записані у файл.", "EXIF, GPS, rotation, caption, keywords, creator, copyright, and rating will be embedded."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if skippedVideos > 0 {
                    Text(tr("Відеофайлів у виборі (\(skippedVideos)) — вони пропускаються при конвертації фото.", "Videos in selection (\(skippedVideos)) will be skipped during photo conversion."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .formStyle(.grouped)

            if let frac = lib.progressFraction, lib.busy {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        ProgressView(value: min(max(frac, 0), 1))
                        Text("\(Int((min(max(frac, 0), 1) * 100).rounded()))%")
                            .font(.callout.monospacedDigit().weight(.semibold))
                    }
                    if let txt = lib.loadingText {
                        Text(txt).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
            }

            HStack {
                Spacer()
                Button(isEmbedded ? tr("Назад до сітки", "Back to Grid") : tr("Скасувати", "Cancel")) {
                    if isEmbedded { lib.setTab(.grid) } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
                Button(tr("Експортувати \(list.count)", "Export \(list.count)")) {
                    guard let dest else { return }
                    UserDefaults.standard.set(dest.path, forKey: "export.dest")
                    lib.runExport(list, to: dest, maxPixel: maxPixel > 0 ? maxPixel : nil, quality: quality, format: format)
                    if !isEmbedded { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(dest == nil || list.isEmpty || lib.busy)
            }
            .padding(20)
        }
        .frame(maxWidth: isEmbedded ? 620 : 540, maxHeight: isEmbedded ? 540 : 470)
        .onAppear {
            if lib.targetItems.filter({ !$0.isVideo }).isEmpty && lib.taggedCount > 0 { taggedOnly = true }
        }
    }
}

// MARK: - Метадані IPTC

struct MetadataEditorView: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    let targets: [PhotoItem]

    @LocalState var caption = ""
    @LocalState var keywords = ""
    @LocalState var creator = ""
    @LocalState var copyright = ""
    @LocalState var addKeywords = true

    private var multi: Bool { targets.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(multi ? tr("Метадані для \(targets.count) фото", "Metadata for \(targets.count) Photos") : tr("Метадані: \(targets.first?.name ?? "")", "Metadata: \(targets.first?.name ?? "")"))
                .font(.title2.bold())
                .lineLimit(1)
                .padding([.top, .horizontal], 20)
            if multi {
                Text(tr("Порожні поля не змінюються.", "Empty fields remain unchanged."))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
            Form {
                LabeledContent(tr("Підпис", "Caption")) {
                    TextEditor(text: $caption)
                        .font(.body)
                        .frame(height: 80)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.3)))
                }
                TextField(tr("Ключові слова", "Keywords"), text: $keywords, prompt: Text(tr("через кому: весілля, Київ, портрет", "comma-separated: wedding, Kyiv, portrait")))
                if multi {
                    Toggle(tr("Додати до наявних ключових слів (а не замінити)", "Append to existing keywords (do not replace)"), isOn: $addKeywords)
                }
                TextField(tr("Автор", "Creator"), text: $creator)
                TextField(tr("Копірайт", "Copyright"), text: $copyright, prompt: Text(tr("© 2026 Ім'я Прізвище", "© 2026 Your Name")))
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button(tr("Скасувати", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Зберегти", "Save")) { save() }.keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 560, height: 470)
        .onAppear(perform: load)
    }

    private func load() {
        guard let first = targets.first else { return }
        if !multi {
            caption = first.ann.caption
            keywords = first.ann.keywords.joined(separator: ", ")
            creator = first.ann.creator
            copyright = first.ann.copyright
        } else {
            // Показуємо спільні значення
            let all = targets.map(\.ann)
            if all.allSatisfy({ $0.creator == first.ann.creator }) { creator = first.ann.creator }
            if all.allSatisfy({ $0.copyright == first.ann.copyright }) { copyright = first.ann.copyright }
        }
    }

    private func save() {
        let kw = keywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if multi {
            lib.applyMetadata(targets,
                              caption: caption.isEmpty ? nil : caption,
                              keywords: kw.isEmpty ? nil : kw,
                              addKeywords: addKeywords,
                              creator: creator.isEmpty ? nil : creator,
                              copyright: copyright.isEmpty ? nil : copyright)
        } else {
            lib.applyMetadata(targets, caption: caption, keywords: kw, addKeywords: false,
                              creator: creator, copyright: copyright)
        }
        dismiss()
    }
}

/// Передає прогрес імпорту з фонового потоку в інтерфейс
final class IngestTracker: @unchecked Sendable {
    var onChange: ((Int, Int) -> Void)?
    func report(_ done: Int, _ total: Int) {
        DispatchQueue.main.async { [self] in onChange?(done, total) }
    }
}
