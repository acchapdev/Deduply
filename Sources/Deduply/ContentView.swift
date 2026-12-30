import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LocalImageView: View {
    let url: URL
    var body: some View {
        Thumbnail(url: url)
            .frame(width: 96, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            else { ZStack { Color.gray.opacity(0.15); Image(systemName: "photo").foregroundStyle(.secondary) } }
        }
        .task(id: url) {
            image = await Self.load(url)
        }
    }

    /// `nonisolated async`, so decoding stays off the main actor.
    private nonisolated static func load(_ url: URL) async -> CGImage? {
        if Task.isCancelled { return nil }   // scrolled away before it started
        // Fills 96×72 points on a Retina display, portrait photos included.
        return ImageHasher.thumbnail(of: url, maxPixelSize: 288)
    }
}

enum AppTab: String, CaseIterable, Identifiable { case scan = "Scan", duplicates = "Duplicates", organize = "Organize", library = "Library"; var id: String { rawValue } }

struct ContentView: View {
    @StateObject private var scanner = Scanner()
    @StateObject private var organizer = Organizer(legacyIndexURL: Organizer.defaultLegacyIndexURL)
    @State private var settings = ScanSettings()
    @State private var tab: AppTab = .scan
    @State private var searchText = ""
    @State private var fromDate: Date? = nil
    @State private var toDate: Date? = nil
    @State private var formatFilter = "All"
    @AppStorage("destinationPath") private var savedDestination = ""

    let dateFmt: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f
    }()

    var body: some View {
        NavigationSplitView {
            List(AppTab.allCases, selection: $tab) { t in
                Label(t.rawValue, systemImage: icon(for: t)).tag(t)
            }
            .navigationTitle("Deduply")
        } detail: {
            switch tab {
            case .scan: scanView
            case .duplicates: duplicatesView
            case .organize: organizeView
            case .library: libraryView
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .onAppear {
            organizer.loadIndex()
            if settings.destination == nil, !savedDestination.isEmpty {
                settings.destination = URL(fileURLWithPath: savedDestination, isDirectory: true)
            }
        }
    }

    func icon(for t: AppTab) -> String {
        switch t { case .scan: return "magnifyingglass"; case .duplicates: return "rectangle.duplicate"; case .organize: return "folder.badge.plus"; case .library: return "photo.on.rectangle" }
    }

    // MARK: Scan

    var scanView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("1. Choose folders").font(.headline)
                Text("Mounted NAS shares (SMB/NFS) and external drives appear under /Volumes — mount them first, then add them here. You can add several roots; duplicates are found across all of them.")
                    .foregroundStyle(.secondary)
                Button("Add folder…") { pickFolder { settings.roots.append($0) } }
                ForEach(settings.roots, id: \.self) { root in
                    HStack { Image(systemName: "folder"); Text(root.path).lineLimit(1); Spacer()
                        Button("Remove", role: .destructive) { settings.roots.removeAll { $0 == root } } }
                }
                if !settings.roots.isEmpty {
                    Text("/Volumes now:").font(.subheadline)
                    ForEach(volumes, id: \.self) { v in
                        HStack { Text(v.path); Spacer()
                            if !settings.roots.contains(v) { Button("Add") { settings.roots.append(v) } } }
                    }
                }
                Divider()
                Text("2. Duplicate definition").font(.headline)
                Picker("Mode", selection: $settings.mode) {
                    ForEach(DuplicateMode.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if settings.mode != .exact {
                    HStack { Text("Near-duplicate tolerance"); Slider(value: Binding(
                        get: { Double(settings.perceptualThreshold) },
                        set: { settings.perceptualThreshold = Int($0) }), in: 0...16, step: 1)
                        Text("\(settings.perceptualThreshold) bits").frame(width: 50) }
                    Text("0 = pixel-identical hash only; 6 catches re-saves, resizes and mild crops. Higher = more (and possibly false) matches.").foregroundStyle(.secondary)
                }
                Toggle("Include hidden files", isOn: $settings.includeHidden)
                Divider()
                HStack {
                    Button(scanner.isScanning ? "Cancel" : "Scan for duplicates") {
                        if scanner.isScanning { scanner.cancel() } else { scanner.scan(settings: settings) }
                    }.buttonStyle(.action).disabled(settings.roots.isEmpty)
                    if scanner.isScanning { ProgressView().controlSize(.small) }
                    Text(scanner.progressText).foregroundStyle(.secondary)
                }
                if let err = scanner.errorMessage { Text(err).foregroundStyle(.red) }
                Text("\(scanner.scannedCount) images scanned · \(scanner.groups.count) duplicate groups · \(scanner.groups.reduce(0) { $0 + $1.wastedBytes }) bytes in culled copies")
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    var volumes: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/Volumes"),
                                                      includingPropertiesForKeys: nil))?.sorted { $0.path < $1.path } ?? []
    }

    // MARK: Duplicates

    var duplicatesView: some View {
        Group {
            if scanner.groups.isEmpty {
                ContentUnavailableView("No duplicates yet", systemImage: "rectangle.duplicate",
                                       description: Text("Run a scan first."))
            } else {
                VStack {
                    HStack {
                        Text("\(scanner.groups.count) groups · \(ByteCountFormatter.string(fromByteCount: scanner.groups.reduce(0) { $0 + $1.wastedBytes }, countStyle: .file)) reclaimable if culled")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Keep newest in every group") { for i in scanner.groups.indices { scanner.groups[i].keeperID = scanner.groups[i].members.max(by: { $0.modificationDate < $1.modificationDate })?.id } }
                        Button("Keep largest in every group") { for i in scanner.groups.indices { scanner.groups[i].keeperID = scanner.groups[i].members.max(by: { $0.sizeBytes < $1.sizeBytes })?.id } }
                    }.padding(.horizontal)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(scanner.groups) { group in
                                groupCard(group)
                            }
                        }.padding()
                    }
                }
            }
        }
    }

    @ViewBuilder func groupCard(_ group: DuplicateGroup) -> some View {
        let idx = scanner.groups.firstIndex { $0.id == group.id } ?? 0
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(group.isExact ? "Exact duplicates" : "Near-duplicates")
                    .font(.headline)
                Text(group.kind.rawValue.capitalized).foregroundStyle(.secondary)
                Spacer()
                Text("\(group.members.count) copies · \(group.wastedBytes.formatted(.byteCount(style: .file))) culled")
                    .foregroundStyle(.secondary)
            }
            ForEach(group.members) { member in
                HStack(spacing: 12) {
                    LocalImageView(url: member.url)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.fileName).fontWeight(.semibold)
                        Text(member.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text("\(dateFmt.string(from: member.bestDate))\(member.captureDate == nil ? " (file date — no EXIF)" : "") · \(member.formattedSize) · \(member.pixelWidth)×\(member.pixelHeight) · sha256 \(String(member.sha256.prefix(10)))… · dHash \(String(member.dHash, radix: 16))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if group.keeper?.id == member.id {
                        Label("Keep", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Keep this") { scanner.groups[idx].keeperID = member.id }
                        Text("culled").foregroundStyle(.secondary)
                    }
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([member.url]) }
                }
                .padding(8)
                .background(group.keeper?.id == member.id ? Color.green.opacity(0.08) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            Text("Culled copies are only excluded from the Organize copy — nothing is ever deleted.").font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator))
    }

    // MARK: Organize

    var organizeView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Copy-only organize").font(.headline)
                Text("Copies every scanned image into the destination under its capture date (EXIF, falling back to file date). Sources are never moved or deleted. A searchable index.json is written into the destination.")
                    .foregroundStyle(.secondary)
                HStack {
                    Text(settings.destination?.path ?? "No destination chosen")
                    Button("Choose destination…") { pickFolder { settings.destination = $0; savedDestination = $0.path } }
                }
                Picker("Folder layout", selection: $settings.layout) {
                    ForEach(DateFolderLayout.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Exclude culled duplicates (keep only the chosen keeper per group)", isOn: $settings.copyKeepersOnly)
                Text("\(scanner.records.count) scanned · \(scanner.groups.flatMap(\.culled).count) culled copies will be excluded").foregroundStyle(.secondary)
                HStack {
                    Button(organizer.isCopying ? "Cancel" : "Copy organized") {
                        if organizer.isCopying { organizer.cancel() }
                        else { organizer.organize(records: scanner.records, groups: scanner.groups, settings: settings) }
                    }.buttonStyle(.action).disabled(scanner.records.isEmpty || settings.destination == nil)
                    if organizer.isCopying { ProgressView().controlSize(.small) }
                    Text(organizer.progressText).foregroundStyle(.secondary)
                }
                if let err = organizer.errorMessage { Text(err).foregroundStyle(.red) }
            }.padding()
        }
    }

    // MARK: Library (searchable after organizing)

    var filteredLibrary: [LibraryEntry] {
        organizer.library.filter { e in
            (searchText.isEmpty || e.fileName.localizedCaseInsensitiveContains(searchText) || e.url.path.localizedCaseInsensitiveContains(searchText))
                && (fromDate.map { e.date >= $0 } ?? true)
                && (toDate.map { e.date <= $0 } ?? true)
                && (formatFilter == "All" || e.format == formatFilter)
        }
    }

    var libraryView: some View {
        VStack {
            HStack {
                TextField("Search filename or path…", text: $searchText).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                DatePicker("From", selection: Binding(get: { fromDate ?? .distantPast }, set: { fromDate = $0 == .distantPast ? nil : $0 }), displayedComponents: .date)
                DatePicker("To", selection: Binding(get: { toDate ?? .distantFuture }, set: { toDate = $0 == .distantFuture ? nil : $0 }), displayedComponents: .date)
                Picker("Format", selection: $formatFilter) {
                    Text("All").tag("All"); ForEach(Set(organizer.library.map(\.format)).sorted(), id: \.self) { Text($0.uppercased()).tag($0) }
                }
                Button("Reload index") { organizer.loadIndex() }
            }.padding()
            if filteredLibrary.isEmpty {
                ContentUnavailableView("No organized images yet", systemImage: "photo.on.rectangle",
                                       description: Text("Organize a scan first, or reload the index from ~/Library/Application Support/Deduply/index.json."))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(filteredLibrary) { e in
                            VStack(alignment: .leading, spacing: 4) {
                                LocalImageView(url: e.url)
                                Text(e.fileName).font(.caption).lineLimit(1)
                                Text("\(dateFmt.string(from: e.date)) · \(e.sizeBytes.formatted(.byteCount(style: .file)))").font(.caption2).foregroundStyle(.secondary)
                            }
                            .onTapGesture { NSWorkspace.shared.open(e.url) }
                        }
                    }.padding()
                }
            }
        }
    }

    func pickFolder(_ onPick: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        panel.message = "Choose a folder"
        if panel.runModal() == .OK, let url = panel.url { onPick(url) }
    }
}
