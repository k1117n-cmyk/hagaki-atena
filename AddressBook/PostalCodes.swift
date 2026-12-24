import SwiftUI

struct PostalCandidate: Equatable, Hashable {
    let label: String
    let address: String
}

struct PostalDataset {
    let date: String
    let entries: [String: [PostalCandidate]]

    static let source = URL(string: "https://www.post.japanpost.jp/service/search/zipcode/download/utf/zip/utf_ken_all.zip")!

    static func load(_ url: URL) throws -> Self {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 8_000_000 else {
            throw BookError("郵便番号データのZIP容量が大きすぎます。")
        }
        let data = try Data(contentsOf: url)
        // Japan Post publishes a single CSV in a ZIP. Read its DOS modification date.
        let name = Data("utf_ken_all.csv".utf8)
        guard data.count >= 30 + name.count, data.count <= 8_000_000,
              data.prefix(4) == Data([80, 75, 3, 4]),
              Int(data[26]) + Int(data[27]) * 256 == name.count,
              data[30..<(30 + name.count)] == name else {
            throw BookError("郵便番号データのZIP形式が不正です。")
        }
        let dosDate = Int(data[12]) + Int(data[13]) * 256
        let year = 1980 + (dosDate >> 9)
        let month = (dosDate >> 5) & 15
        let day = dosDate & 31
        guard (1...12).contains(month), (1...31).contains(day) else {
            throw BookError("郵便番号データの日付が不正です。")
        }
        let date = String(format: "%04d-%02d-%02d", year, month, day)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, "utf_ken_all.csv"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        var csv = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            csv.append(chunk)
            if csv.count > 32_000_000 {
                process.terminate()
                process.waitUntilExit()
                throw BookError("郵便番号データの容量が大きすぎます。")
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0, String(data: csv, encoding: .utf8) != nil else {
            throw BookError("郵便番号データを展開できません。")
        }

        var entries = [String: [PostalCandidate]]()
        var prefectures = Set<String>()
        try AddressCSV.parse(csv) { _, fields in
            guard fields.count == 15, fields[2].count == 7,
                  try normalizedPostal(fields[2]) == fields[2],
                  !fields[6].isEmpty, !fields[7].isEmpty, !fields[8].isEmpty else {
                throw BookError("郵便番号データの項目が不正です。")
            }
            let city = fields[6] + fields[7]
            let town = fields[8]
            let prefix = String(town.prefix { $0 != "（" })
            let wholeCity = town != "一円" && town.hasSuffix("一円")
                && fields[7].hasSuffix(String(town.dropLast(2)))
            let followedByNumber = town.hasSuffix("の次に番地がくる場合")
                && fields[7].hasSuffix(String(town.dropLast("の次に番地がくる場合".count)))
            let address = town == "以下に掲載がない場合" || wholeCity || followedByNumber ? city : city + prefix
            let candidate = PostalCandidate(label: city + town, address: address)
            if !(entries[fields[2]] ?? []).contains(candidate) {
                entries[fields[2], default: []].append(candidate)
            }
            prefectures.insert(fields[6])
        }
        guard entries.count >= 100_000, prefectures.count == 47 else {
            throw BookError("全国版の郵便番号データを確認できません。")
        }
        return Self(date: date, entries: entries)
    }

    static func download() async throws -> (Data, PostalDataset) {
        try await Task.detached(priority: .utility) {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            var request = URLRequest(url: PostalDataset.source, cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = 60
            let (file, response) = try await session.download(for: request)
            defer { try? FileManager.default.removeItem(at: file) }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https", http.url?.host == PostalDataset.source.host,
                  let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= 8_000_000 else {
                throw BookError("日本郵便からデータを取得できません。")
            }
            let dataset = try PostalDataset.load(file)
            return (try Data(contentsOf: file), dataset)
        }.value
    }
}

@MainActor
final class PostalDirectory: ObservableObject {
    @Published private(set) var dataset: PostalDataset?
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var lastUpdated: Date?
    private let bundledURL: URL?
    private let cacheURL: URL?
    private var loaded = false

    init(bundledURL: URL? = Bundle.main.url(forResource: "PostalCodes", withExtension: "zip"),
         cacheURL: URL? = nil) {
        self.bundledURL = bundledURL
        self.cacheURL = cacheURL
    }

    func load() async {
        guard !loaded, !busy else { return }
        busy = true
        defer { busy = false; loaded = true }
        let bundled = bundledURL
        let cache = cacheURL
        let result = await Task.detached(priority: .utility) { () -> (PostalDataset?, Date?) in
            let original = bundled.flatMap { try? PostalDataset.load($0) }
            let updated = cache.flatMap { try? PostalDataset.load($0) }
            if let updated, updated.date >= (original?.date ?? "") {
                let modified = try? cache?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                return (updated, modified)
            }
            return (original, nil)
        }.value
        dataset = result.0
        lastUpdated = result.1
        if result.0 == nil { message = "郵便番号データを読み込めません。設定から更新してください。" }
    }

    func update(fetch: @Sendable () async throws -> (Data, PostalDataset) = { try await PostalDataset.download() }) async {
        guard !busy, let cacheURL else { return }
        if !loaded { await load() }
        guard !busy else { return }
        busy = true
        message = ""
        defer { busy = false }
        do {
            let (data, updated) = try await fetch()
            guard updated.date >= (dataset?.date ?? "") else {
                throw BookError("取得したデータは現在のデータより古いため、更新を中止しました。")
            }
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: cacheURL, options: .atomic)
            dataset = updated
            lastUpdated = Date()
            loaded = true
            message = "郵便番号データを更新しました。"
        } catch {
            message = "更新できませんでした。\(error.localizedDescription)"
        }
    }

    func candidates(for postal: String) -> [PostalCandidate] {
        guard let key = try? normalizedPostal(postal) else { return [] }
        return dataset?.entries[key] ?? []
    }
}

final class PostalFieldState: ObservableObject {
    private var lastAutomaticAddress: String?
    private(set) var editedPostal = false

    static func display(_ postal: String) -> String {
        guard let digits = try? normalizedPostal(postal) else { return postal }
        return String(digits.prefix(3)) + "-" + String(digits.dropFirst(3))
    }

    func input(_ value: String, previous: String, address: inout String,
               candidates: [PostalCandidate]) -> String {
        editedPostal = true
        if let digits = try? normalizedPostal(value), (try? normalizedPostal(previous)) != digits {
            if address == lastAutomaticAddress { address = "" }
            lastAutomaticAddress = nil
            autofill(&address, candidates: candidates)
        }
        return Self.display(value)
    }

    func autofill(_ address: inout String, candidates: [PostalCandidate]) {
        if candidates.count == 1, let candidate = candidates.first,
           address.isEmpty || address == lastAutomaticAddress {
            address = select(candidate)
        }
    }

    func select(_ candidate: PostalCandidate) -> String {
        lastAutomaticAddress = candidate.address
        return candidate.address
    }
}

// Keep the AppKit field editor in sync while the user types. SwiftUI's TextField
// can retain its unformatted editing string until focus moves to another field.
private struct PostalNumberField: NSViewRepresentable {
    let label: String
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .right
        field.placeholderString = "012-3456"
        field.setAccessibilityLabel(label)
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if let editor = field.currentEditor() as? NSTextView {
            if !editor.hasMarkedText(), editor.string != text {
                let position = min(editor.selectedRange().location, text.utf16.count)
                editor.string = text
                editor.setSelectedRange(NSRange(location: position, length: 0))
            }
        } else if field.stringValue != text {
            field.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView,
                  !editor.hasMarkedText() else { return }
            let entered = editor.string
            let selection = editor.selectedRange()
            text.wrappedValue = entered
            let formatted = text.wrappedValue
            guard entered != formatted else { return }
            editor.string = formatted
            let adjustment = formatted.utf16.count - entered.utf16.count
            let position = selection.location > 3 ? selection.location + adjustment : selection.location
            editor.setSelectedRange(NSRange(location: max(0, min(position, formatted.utf16.count)), length: 0))
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
            field.stringValue = text.wrappedValue
        }
    }
}

struct PostalAddressFields: View {
    @ObservedObject var directory: PostalDirectory
    @Binding var postal: String
    @Binding var address: String
    var required = false
    @StateObject private var state = PostalFieldState()

    var body: some View {
        let label = required ? "郵便番号（必須）" : "郵便番号"
        LabeledContent(label) {
            PostalNumberField(label: label, text: Binding(
                get: { PostalFieldState.display(postal) },
                set: { value in
                    var newAddress = address
                    postal = state.input(value, previous: postal, address: &newAddress,
                                         candidates: directory.candidates(for: value))
                    if newAddress != address { address = newAddress }
                }))
                .frame(minWidth: 100)
        }
        let candidates = directory.candidates(for: postal)
        if !candidates.isEmpty {
            Menu(candidates.count > 1 ? "住所の候補を選択" : "郵便番号から住所を入力") {
                ForEach(candidates, id: \.self) { candidate in
                    Button(candidate.label) { address = state.select(candidate) }
                }
            }
        } else if (try? normalizedPostal(postal)) != nil {
            Text(directory.busy ? "郵便番号データを読み込み中…" :
                    directory.dataset == nil ? "住所検索を利用できません。手入力できます。" :
                    "該当する住所がありません。手入力できます。")
                .font(.caption).foregroundStyle(.secondary)
        }
        TextField(required ? "住所（必須）" : "住所", text: $address, axis: .vertical)
            .onChange(of: directory.dataset?.date) {
                if state.editedPostal {
                    var newAddress = address
                    state.autofill(&newAddress, candidates: directory.candidates(for: postal))
                    if newAddress != address { address = newAddress }
                }
            }
    }
}

struct PostalSettings: View {
    @ObservedObject var directory: PostalDirectory

    var body: some View {
        Form {
            Section("郵便番号データ") {
                LabeledContent("CSVファイルの日付", value: directory.dataset?.date ?? "未取得")
                LabeledContent("最終取得日", value: directory.lastUpdated?.formatted(date: .numeric, time: .omitted) ?? "同梱データ")
                if directory.busy { ProgressView().controlSize(.small) }
                Button("郵便番号データを更新") { Task { await directory.update() } }
                    .disabled(directory.busy)
                if !directory.message.isEmpty {
                    Text(directory.message).font(.callout)
                }
                Text("日本郵便の全国版データを利用します。更新時のみインターネット接続が必要です。")
                    .font(.caption).foregroundStyle(.secondary)
                Link("日本郵便の郵便番号データ", destination: URL(string:
                    "https://www.post.japanpost.jp/service/search/zipcode/download/utf-zip.html")!)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 250)
        .task { await directory.load() }
    }
}
