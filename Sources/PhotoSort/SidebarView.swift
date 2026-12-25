import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DriveStyle {
    let icon: String
    let badge: String
    let color: Color

    static func detect(_ url: URL) -> DriveStyle {
        if url.path == "/" { return DriveStyle(icon: "internaldrive.fill", badge: "MAC", color: Color(red: 0.30, green: 0.58, blue: 0.94)) }
        let fm = FileManager.default
        let name = url.lastPathComponent.uppercased()
        let v = try? url.resourceValues(forKeys: [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey])
        if fm.fileExists(atPath: url.appendingPathComponent("DCIM").path) || name.contains("SD") || name.contains("EOS") || name.contains("NIKON") || name.contains("SONY") {
            return DriveStyle(icon: "sdcard.fill", badge: "SD", color: Color(red: 0.92, green: 0.56, blue: 0.22))
        }
        if name.contains("M2") || name.contains("NVME") || name.contains("SSD") || name.contains("SAMSUNG") || name.contains("SANDISK") {
            return DriveStyle(icon: "externaldrive.fill", badge: "SSD", color: Color(red: 0.24, green: 0.74, blue: 0.56))
        }
        if v?.volumeIsRemovable == true {
            return DriveStyle(icon: "externaldrive.connected.to.line.below.fill", badge: "USB", color: Color(red: 0.26, green: 0.68, blue: 0.78))
        }
        if name.contains("HDD") || name.contains("TB") {
            return DriveStyle(icon: "externaldrive.fill", badge: "HDD", color: Color(red: 0.56, green: 0.62, blue: 0.74))
        }
        return DriveStyle(icon: "externaldrive.fill", badge: "DISK", color: Color(red: 0.38, green: 0.66, blue: 0.88))
    }
}

struct SidebarView: View {
    @EnvironmentObject var lib: Library
    @LocalState var volumes: [URL] = []

    private var favorites: [(String, String, URL)] {
        let fm = FileManager.default
        var list: [(String, String, URL)] = [("Домівка", "house.fill", fm.homeDirectoryForCurrentUser)]
        if let u = fm.urls(for: .picturesDirectory, in: .userDomainMask).first { list.append(("Зображення", "photo.fill", u)) }
        if let u = fm.urls(for: .desktopDirectory, in: .userDomainMask).first { list.append(("Робочий стіл", "menubar.rectangle", u)) }
        if let u = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first { list.append(("Завантаження", "arrow.down.circle.fill", u)) }
        if let u = fm.urls(for: .documentDirectory, in: .userDomainMask).first { list.append(("Документи", "doc.fill", u)) }
        return list.filter { fm.fileExists(atPath: $0.2.path) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sectionHeader("ДИСКИ ТА НОСІЇ")
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(volumes, id: \.path) { vol in
                            let style = DriveStyle.detect(vol)
                            FolderNodeView(url: vol, displayName: volumeName(vol), subtitle: volumeSpace(vol),
                                           icon: style.icon, driveStyle: style, depth: 0)
                        }
                    }
                    sectionHeader("ОБРАНЕ")
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(favorites, id: \.2.path) { fav in
                            FolderNodeView(url: fav.2, displayName: fav.0, subtitle: nil, icon: fav.1, driveStyle: nil, depth: 0)
                        }
                    }
                }.padding(.vertical, 8).padding(.horizontal, 6)
            }
            Divider()
            HStack(spacing: 6) {
                Button { lib.openFolderPanel() } label: { Label("Відкрити…", systemImage: "folder.badge.plus") }.buttonStyle(.plain).font(.callout)
                Spacer()
                Button { refreshVolumes(); lib.folderTreeVersion += 1 } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help("Оновити диски")
            }.padding(.horizontal, 10).padding(.vertical, 7).background(lib.theme.accent.opacity(0.08))
        }
        .background(lib.theme.sidebarBackground)
        .onAppear(perform: refreshVolumes)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in refreshVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in refreshVolumes() }
    }

    private func sectionHeader(_ t: String) -> some View {
        Text(t).font(.caption2.weight(.bold)).foregroundStyle(.secondary).padding(.horizontal, 8)
    }

    private func refreshVolumes() {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        var list: [URL] = [URL(fileURLWithPath: "/")]
        if let m = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) {
            for u in m where u.path != "/" && u.path.hasPrefix("/Volumes/") && !list.contains(where: { $0.standardizedFileURL == u.standardizedFileURL }) { list.append(u) }
        }
        volumes = list
    }

    private func volumeName(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName) ?? (url.path == "/" ? "Macintosh HD" : url.lastPathComponent)
    }

    private func volumeSpace(_ url: URL) -> String? {
        let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        guard let total = v?.volumeTotalCapacity, total > 0 else { return nil }
        let imp = v?.volumeAvailableCapacityForImportantUsage ?? 0
        let reg = Int64(v?.volumeAvailableCapacity ?? 0)
        let free: Int64? = imp > 0 ? imp : (reg > 0 ? reg : nil)
        guard let free else { return nil }
        return "\(Fmt.size(free)) вільно з \(Fmt.size(Int64(total)))"
    }
}

private struct SidebarSimpleRow: View {
    @EnvironmentObject var lib: Library
    let url: URL; let title: String; let icon: String
    @LocalState var dropTargeted = false
    private var isActive: Bool { lib.folderURL?.standardizedFileURL == url.standardizedFileURL }
    private var tag: FolderTagColor { lib.folderColor(for: url) }
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(tag != .none ? tag.color : lib.theme.folderIconColor).frame(width: 16)
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if tag != .none { Circle().fill(tag.color).frame(width: 8, height: 8) }
        }
        .font(.callout).padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(dropTargeted ? lib.theme.accent.opacity(0.28) : (isActive ? lib.theme.accent.opacity(0.22) : (tag != .none ? tag.color.opacity(0.16) : .clear))))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(dropTargeted ? lib.theme.accent : .clear, lineWidth: 1.5))
        .contentShape(Rectangle()).onTapGesture { lib.open(folder: url) }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { SidebarDropHelper.handle(providers: $0, into: url, lib: lib) }
        .contextMenu { FolderContextMenu(url: url) }
    }
}

private struct FolderNodeView: View {
    @EnvironmentObject var lib: Library
    let url: URL; let displayName: String; let subtitle: String?; let icon: String; let driveStyle: DriveStyle?; let depth: Int
    @LocalState var expanded = false; @LocalState var children: [URL]? = nil; @LocalState var loading = false
    @LocalState var dropTargeted = false; @LocalState var hovering = false
    private var isDisk: Bool { driveStyle != nil }
    private var isActive: Bool { lib.folderURL?.standardizedFileURL == url.standardizedFileURL }
    private var tag: FolderTagColor { lib.folderColor(for: url) }
    private static let hiddenRoot: Set<String> = ["bin","cores","dev","etc","home","net","opt","private","sbin","tmp","usr","var","Volumes"]
    private var rowFill: Color {
        if dropTargeted { return lib.theme.accent.opacity(0.32) }
        if isActive { return lib.theme.accent.opacity(0.24) }
        if tag != .none { return tag.color.opacity(0.18) }
        if let ds = driveStyle { return ds.color.opacity(0.11) }
        return hovering ? lib.theme.accent.opacity(0.09) : .clear
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Button { if expanded { expanded = false } else { expanded = true; loadChildren() } } label: {
                    Group {
                        if loading { ProgressView().controlSize(.mini) }
                        else if children?.isEmpty == true { Color.clear }
                        else { Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary) }
                    }.frame(width: 14, height: 14)
                }.buttonStyle(.plain)
                Image(systemName: icon)
                    .font(.system(size: isDisk ? 15 : 13))
                    .foregroundStyle(tag != .none ? tag.color : (driveStyle?.color ?? lib.theme.folderIconColor))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Text(displayName).font(isDisk ? .callout.weight(.semibold) : .callout).lineLimit(1).truncationMode(.middle)
                        if let ds = driveStyle {
                            Text(ds.badge)
                                .font(.system(size: 8, weight: .bold))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(ds.color.opacity(0.24), in: RoundedRectangle(cornerRadius: 3))
                                .foregroundStyle(ds.color)
                        }
                    }
                    if let subtitle { Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 2)
                if tag != .none { Circle().fill(tag.color).frame(width: 8, height: 8) }
                if hovering { Button { lib.promptNewFolder(inside: url) } label: { Image(systemName: "folder.badge.plus").font(.system(size: 11)).foregroundStyle(lib.theme.accent) }.buttonStyle(.plain) }
            }
            .padding(.leading, CGFloat(min(depth, 8)) * 12 + 4).padding(.trailing, 6).padding(.vertical, isDisk ? 5 : 3.5)
            .background(RoundedRectangle(cornerRadius: 8).fill(rowFill))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(dropTargeted || isActive ? lib.theme.accent.opacity(0.70) : (tag != .none ? tag.color.opacity(0.55) : (driveStyle?.color.opacity(0.32) ?? .clear)), lineWidth: dropTargeted ? 1.8 : 1))
            .contentShape(Rectangle()).onHover { hovering = $0 }.onTapGesture { lib.open(folder: url) }
            .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { SidebarDropHelper.handle(providers: $0, into: url, lib: lib) }
            .contextMenu { FolderContextMenu(url: url) }
            if expanded, let children, !children.isEmpty {
                ForEach(children, id: \.path) { child in FolderNodeView(url: child, displayName: child.lastPathComponent, subtitle: nil, icon: "folder.fill", driveStyle: nil, depth: depth + 1) }
            }
        }
        .onChange(of: lib.folderTreeVersion) { _ in
            if lib.expandFolderURL?.standardizedFileURL == url.standardizedFileURL { expanded = true; DispatchQueue.main.async { lib.expandFolderURL = nil } }
            if expanded { loadChildren() }
        }
    }
    private func loadChildren() {
        loading = true; let target = url
        DispatchQueue.global(qos: .userInitiated).async {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]; let ks = Set(keys)
            let raw = (try? FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            let dirs = raw.filter { u in
                if target.path == "/" && FolderNodeView.hiddenRoot.contains(u.lastPathComponent) { return false }
                guard let v = try? u.resourceValues(forKeys: ks) else { return false }
                return v.isDirectory == true && v.isPackage != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            DispatchQueue.main.async { children = dirs; loading = false }
        }
    }
}

private struct FolderContextMenu: View {
    @EnvironmentObject var lib: Library; let url: URL
    var body: some View {
        Button("Відкрити папку") { lib.open(folder: url) }
        Button("Нова папка тут…") { lib.promptNewFolder(inside: url) }
        Menu("Колір папки") {
            ForEach(FolderTagColor.allCases) { c in
                Button { lib.setFolderColor(c, for: url) } label: { Text(lib.folderColor(for: url) == c ? "✓ \(c.title)" : c.title) }
            }
        }
        Divider()
        if lib.hasClipboardFiles {
            Button("Вставити сюди (копіювати)") { lib.pasteFromClipboard(into: url, move: false) }
            Button("Вставити сюди (перемістити)") { lib.pasteFromClipboard(into: url, move: true) }
            Divider()
        }
        if lib.taggedCount > 0 {
            Button("Копіювати позначені сюди (\(lib.taggedCount))") { lib.transfer(urls: lib.taggedItems.map(\.url), to: url, move: false) }
            Button("Перемістити позначені сюди (\(lib.taggedCount))") { lib.transfer(urls: lib.taggedItems.map(\.url), to: url, move: true) }
            Button("Нова папка з позначеними (\(lib.taggedCount))…") { lib.promptNewFolder(inside: url, offerTransferFrom: lib.taggedItems) }
            Divider()
        }
        if !lib.targetItems.isEmpty {
            Button("Копіювати вибрані сюди (\(lib.targetItems.count))") { lib.transfer(urls: lib.targetItems.map(\.url), to: url, move: false) }
            Button("Перемістити вибрані сюди (\(lib.targetItems.count))") { lib.transfer(urls: lib.targetItems.map(\.url), to: url, move: true) }
            Divider()
        }
        Button("Показати у Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

private enum SidebarDropHelper {
    static func handle(providers: [NSItemProvider], into dest: URL, lib: Library) -> Bool {
        guard !providers.isEmpty else { return false }
        // За замовчуванням перетягування в папку ПЕРЕМІЩУЄ файли (з ⌥ Option — копіює, як у Finder)
        let move = !NSEvent.modifierFlags.contains(.option); let snap = lib.draggedURLs; lib.draggedURLs = []
        let g = DispatchGroup(); let lock = NSLock(); var dropped: [URL] = []
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            g.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { g.leave() }
                let u: URL? = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (item as? URL) ?? (item as? NSURL).map { $0 as URL }
                if let u { lock.lock(); dropped.append(u); lock.unlock() }
            }
        }
        g.notify(queue: .main) {
            let final = (dropped.count == 1 && snap.contains(dropped[0]) && snap.count > 1) ? snap : dropped
            if !final.isEmpty { lib.transfer(urls: final, to: dest, move: move) }
        }
        return true
    }
}
