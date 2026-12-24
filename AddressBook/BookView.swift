import SwiftUI
import UniformTypeIdentifiers

struct BookView: View {
    @ObservedObject var book: BookModel
    @ObservedObject var postalDirectory: PostalDirectory

    @StateObject private var historyPanel = HistoryPanel()

    private func showHistory() {
        if historyPanel.window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 440),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "送付記録"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: HistoryView(book: book))
            window.center()
            historyPanel.window = window
        }
        historyPanel.window?.makeKeyAndOrderFront(nil)
    }

    var openCSV: () -> URL? = {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.prompt = "読み込む"
        return panel.runModal() == .OK ? panel.url : nil
    }
    var saveCSV: () -> URL? = {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "住所録.csv"
        panel.prompt = "書き出す"
        return panel.runModal() == .OK ? panel.url : nil
    }

    var body: some View {
        Group {
            if let error = book.loadError {
                ContentUnavailableView("住所録を開けません", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        Text("年賀はがき 100×148mm")
                        #if DEVELOPER_PRINT
                        Menu("開発者試し刷り") {
                            Button("中心十字・目盛り") { book.exportPages(printing:true,proof:.marks) }
                            Button("架空宛名") { book.exportPages(printing:true,proof:.address) }
                        }
                        #endif
                        Button("印刷位置調整") { book.adjusting = true }
                        Button("差出人設定") { book.beginSender() }
                        Button("送付記録") { showHistory() }
                    }.padding(.horizontal).frame(height: 47)
                    Divider().frame(height: 1)
                    HSplitView {
                        sidebar.frame(minWidth: 315, idealWidth: 365, maxWidth: 510)
                        detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Divider()
                    HStack {
                        Text("印刷対象\(book.checkedIDs.count)件（非表示\(book.hiddenCount)件）")
                        Spacer()
                        Button("PDF保存") { book.exportPages(printing: false) }.disabled(book.checkedIDs.isEmpty)
                        Button("印刷") { book.exportPages(printing: true) }.disabled(book.checkedIDs.isEmpty)
                    }.padding(.horizontal).frame(height: 44)
                }
            }
        }
        .frame(minWidth: 780, minHeight: 540)
        .sheet(isPresented: $book.adjusting) { PositionEditor(book: book) }
        .alert("出力できません",isPresented: Binding(
            get: { book.outputError != nil },set: { if !$0 { book.outputError = nil } }
        )) {
            if book.outputRecipient != nil {
                Button(book.outputSender ? "差出人を編集" : "宛先を編集") {
                    book.outputError = nil
                    book.editOutputSource()
                }
            }
            Button("閉じる",role:.cancel) { book.outputError = nil }
        } message: { Text(book.outputError ?? "") }
        .sheet(isPresented: $book.editingSender) {
            SenderEditor(book: book, draft: $book.senderDraft, postalDirectory: postalDirectory)
        }
        .sheet(isPresented: $book.editing) { Editor(book: book, draft: $book.draft, postalDirectory: postalDirectory) }
        .sheet(item: $book.review) { review in
            CSVConfirmation(book: book, review: review)
        }
        .alert("送付記録の保存エラー", isPresented: Binding(
            get: { book.historyError != nil }, set: { if !$0 { book.historyError = nil } }
        )) { Button("閉じる") { book.historyError = nil } } message: {
            Text(book.historyError ?? "")
        }
        .alert("印刷対象を保存できません", isPresented: Binding(
            get: { book.targetError != nil }, set: { if !$0 { book.targetError = nil } }
        )) { Button("閉じる") { book.targetError = nil } } message: {
            Text(book.targetError ?? "")
        }
        .alert("CSVを処理できません", isPresented: Binding(
            get: { book.csvError != nil }, set: { if !$0 { book.csvError = nil } }
        )) { Button("閉じる") { book.csvError = nil } } message: {
            Text(book.csvError ?? "")
        }
        .alert("この宛先を削除しますか？", isPresented: Binding(
            get: { book.deleting != nil }, set: { if !$0 { book.deleting = nil } }
        ), presenting: book.deleting) { target in
            Button("キャンセル", role: .cancel) { book.deleting = nil }
            Button("削除", role: .destructive) {
                book.deleting = target
                book.confirmDelete()
            }
        } message: { target in
            Text(target.destination + "\nこの操作は取り消せません。")
        }
        .alert("削除できません", isPresented: Binding(
            get: { book.deleteError != nil }, set: { if !$0 { book.deleteError = nil } }
        )) { Button("閉じる") { book.deleteError = nil } } message: {
            Text(book.deleteError ?? "")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("住所録").font(.title2.bold())
                Spacer()
                Button { book.begin() } label: { Label("追加", systemImage: "plus") }
                    .keyboardShortcut("n").buttonStyle(.borderedProminent)
            }.padding()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("氏名・組織・住所・郵便番号", text: $book.query).textFieldStyle(.plain)
                if !book.query.isEmpty {
                    Button { book.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("検索を解除")
                }
            }
            .padding(7).background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal).padding(.bottom, 10)
            HStack {
                Button("CSV読み込み") { book.readCSV(from: openCSV()) }
                Button("CSV書き出し") { book.exportCSV(to: saveCSV()) }
                    .help("検索条件にかかわらず全件を登録順で書き出します")
                Spacer()
            }.padding(.horizontal).padding(.bottom, 10)
            if !book.csvStatus.isEmpty {
                HStack {
                    Text(book.csvStatus).font(.callout)
                    Spacer()
                    Button { book.csvStatus = "" } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("通知を閉じる")
                }.padding(.horizontal).padding(.bottom, 8)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button("全件選択") { book.setChecked(book.entries, true) }
                    Button("全件解除") { book.setChecked(book.entries, false) }
                }.disabled(book.entries.isEmpty)
                HStack {
                    Button("検索結果を選択") { book.setChecked(book.filtered, true) }
                    Button("検索結果を解除") { book.setChecked(book.filtered, false) }
                }.disabled(book.filtered.isEmpty)
            }.controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal).padding(.bottom, 8)
            List(book.filtered, selection: $book.selection) { entry in
                HStack(spacing: 12) {
                    Toggle("印刷対象 " + entry.label, isOn: Binding(
                        get: { book.checkedIDs.contains(entry.id) },
                        set: { book.setChecked([entry], $0) }
                    )).toggleStyle(.checkbox).labelsHidden()
                    Image(systemName: entry.kind == .company ? "building.2" :
                            (entry.names.count > 1 ? "person.2" : "person"))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.label).font(.headline)
                        Text(entry.kind == .company ? [entry.department,entry.names[0].full,entry.address]
                            .filter { !$0.isEmpty }.joined(separator:"　") : entry.address)
                            .foregroundStyle(.secondary).font(.callout)
                    }.lineLimit(1)
                }.padding(.vertical, 6)
            }.listStyle(.sidebar)
            .onChange(of: book.query) {
                if book.selected == nil { book.selection = book.filtered.first?.id }
            }
            Divider()
            Text("印刷対象\(book.checkedIDs.count)件（非表示\(book.hiddenCount)件）")
                .font(.headline).padding(.top, 10)
            Text("表示 \(book.filtered.count)件 ／ 登録 \(book.entries.count)件")
                .font(.callout).foregroundStyle(.secondary).padding(12)
        }.background(.bar)
    }

    @ViewBuilder private var detail: some View {
        if let entry = book.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text(entry.kind.rawValue).foregroundStyle(.secondary)
                        Spacer()
                        Button("編集") { book.begin(entry) }
                        Button("削除", role: .destructive) { book.deleting = entry }
                    }
                    CardPreview(book: book,entry: entry)
                    Text(entry.label).font(.largeTitle.bold())
                    Divider()
                    GroupBox("宛先") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("〒" + entry.formattedPostal).monospacedDigit()
                            Text(entry.address)
                            if !entry.building.isEmpty { Text(entry.building) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }
                    GroupBox(entry.kind == .company ? "組織・担当者" : "氏名・敬称") {
                        VStack(alignment: .leading, spacing: 9) {
                            if entry.kind == .company {
                                Text([entry.company,entry.department,entry.role].filter { !$0.isEmpty }
                                    .joined(separator: "　"))
                            }
                            ForEach(entry.names.indices, id: \.self) { i in
                                let n = entry.names[i]
                                HStack {
                                    if !n.full.isEmpty { Text(n.full) }
                                    Text(n.title.isEmpty ? "敬称なし" : n.title).foregroundStyle(.secondary)
                                    if n.omitted { Text("姓省略").font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }
                    if !entry.notes.isEmpty {
                        GroupBox("備考") {
                            Text(entry.notes).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        }
                    }
                }.textSelection(.enabled).padding(32)
            }
        } else if book.entries.isEmpty {
            ContentUnavailableView {
                Label("住所録は空です", systemImage: "person.crop.rectangle.stack")
            } actions: {
                Button("最初の宛先を追加") { book.begin() }
            }
        } else {
            ContentUnavailableView(book.filtered.isEmpty ? "一致する宛先がありません" : "宛先を選択してください",
                                   systemImage: "person.text.rectangle")
        }
    }
}

private struct CSVConfirmation: View {
    @ObservedObject var book: BookModel
    let review: CSVReview
    private var selection: Set<Int> { book.review?.selected ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("CSVの取り込みを確認").font(.title2.bold())
                Text(review.filename).lineLimit(1).truncationMode(.middle)
                let invalid = review.rows.filter { $0.entry == nil }.count
                let duplicates = review.rows.filter(\.duplicate).count
                Text("全\(review.rows.count)件　不正\(invalid)件　重複候補\(duplicates)件")
                    .monospacedDigit().font(.headline)
                Text("選んだ宛先を住所録の末尾に追加します。重複候補もチェックすると取り込めます。")
                    .foregroundStyle(.secondary)
            }.padding(20)
            Divider()
            List(review.rows) { row in
                HStack(alignment: .top, spacing: 12) {
                    Toggle("", isOn: Binding(get: { selection.contains(row.id) }, set: { on in
                        if on { book.review?.selected.insert(row.id) }
                        else { book.review?.selected.remove(row.id) }
                    }))
                    .toggleStyle(.checkbox).labelsHidden().disabled(row.entry == nil)
                    .accessibilityLabel("\(row.id)行目を取り込む")
                    Text("\(row.id)行目").monospacedDigit().foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 5) {
                        if let entry = row.entry {
                            Text(entry.destination).font(.headline)
                            let details = [entry.role] + entry.names.map { $0.full + " " + $0.title }
                            Text(details.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                                .joined(separator: "　")).foregroundStyle(.secondary)
                            if !entry.notes.isEmpty { Text(entry.notes).font(.callout) }
                        }
                        if !row.reason.isEmpty {
                            Label(row.reason, systemImage: row.duplicate ? "doc.on.doc" : "exclamationmark.triangle")
                                .foregroundStyle(row.duplicate ? Color.orange : Color.red)
                        }
                    }
                }.padding(.vertical, 5)
            }
            .overlay {
                if review.rows.isEmpty { Text("ヘッダ以外のデータがありません。") }
            }
            Divider()
            HStack {
                if let error = book.importError { Text(error).foregroundStyle(.red) }
                Spacer()
                Button("キャンセル") { book.cancelCSV() }.keyboardShortcut(.cancelAction)
                Button("\(selection.count)件を取り込む") {
                    book.confirmCSV()
                }.keyboardShortcut(.defaultAction).disabled(selection.isEmpty)
            }.padding(18)
        }.frame(width: 680, height: 540).interactiveDismissDisabled()
    }
}

private final class HistoryPanel: ObservableObject {
    var window: NSWindow?
}

private final class HistorySelection: ObservableObject {
    @Published var selection: Int64?
    @Published var pending: PrintRecord?
}

private struct HistoryView: View {
    @ObservedObject var book: BookModel
    @StateObject private var state = HistorySelection()

    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy年M月d日 HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("印刷日時").frame(width: 190, alignment: .leading)
                Text("宛名")
                Spacer()
            }.font(.headline).padding()
            Divider()
            List(book.history, selection: $state.selection) { item in
                HStack(alignment: .top) {
                    Text(Self.timestamp.string(from: item.printedAt))
                        .monospacedDigit().frame(width: 190, alignment: .leading)
                    Text(item.addressee).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 5)
            }
            .overlay {
                if book.history.isEmpty {
                    ContentUnavailableView("送付記録はありません", systemImage: "envelope")
                }
            }
            Divider()
            HStack {
                Text("\(book.history.count)件").foregroundStyle(.secondary)
                Spacer()
                Button("削除", role: .destructive) {
                    state.pending = book.history.first { $0.id == state.selection }
                }.disabled(state.selection == nil)
            }.padding()
        }
        .frame(minWidth: 480, minHeight: 300)
        .alert("この送付記録を削除しますか？", isPresented: Binding(
            get: { state.pending != nil }, set: { if !$0 { state.pending = nil } }
        ), presenting: state.pending) { record in
            Button("キャンセル", role: .cancel) { state.pending = nil }
            Button("削除", role: .destructive) {
                book.deleteHistory(record)
                if book.historyDeleteError == nil { state.selection = nil }
            }
        } message: { record in
            Text(Self.timestamp.string(from: record.printedAt) + "\n" + record.addressee)
        }
        .alert("削除できません", isPresented: Binding(
            get: { book.historyDeleteError != nil }, set: { if !$0 { book.historyDeleteError = nil } }
        )) { Button("閉じる") { book.historyDeleteError = nil } } message: {
            Text(book.historyDeleteError ?? "")
        }
    }
}
