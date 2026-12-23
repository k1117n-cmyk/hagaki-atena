import SwiftUI

struct Draft {
    var record: Recipient
    var personal: [Name]
    var contact: Name
    var automaticTitle: Bool

    init(_ r: Recipient) {
        record = r
        personal = r.kind == .personal ? r.names : [Name()]
        contact = r.kind == .company ? r.names[0] : Name(title: "御中")
        automaticTitle = r.kind != .company
    }

    var defaultTitle: String {
        contact.surname.trimmingCharacters(in: .whitespaces).isEmpty ? "御中" : "様"
    }

    var result: Recipient {
        var r = record
        if r.kind == .personal {
            r.company = ""
            r.department = ""
            r.role = ""
            r.names = personal
        } else {
            var name = contact
            if automaticTitle { name.title = defaultTitle }
            r.names = [name]
        }
        return r
    }
}

@MainActor
final class BookModel: ObservableObject {
    @Published private(set) var entries = [Recipient]()
    @Published private(set) var loadError: String?
    @Published var query = ""
    @Published var selection: Int64?
    @Published var editing = false
    @Published var draft = Draft(Recipient())
    @Published var editError: String?
    @Published var deleting: Recipient?
    @Published var deleteError: String?
    @Published var review: CSVReview?
    @Published var importError: String?
    @Published var csvError: String?
    @Published var csvStatus = ""
    @Published private(set) var sender = Sender()
    @Published var senderDraft = Sender()
    @Published var editingSender = false
    @Published var senderError: String?
    @Published private(set) var checkedIDs = Set<Int64>()
    @Published var targetError: String?
    @Published private(set) var history = [PrintRecord]()
    @Published var historyError: String?
    @Published var historyDeleteError: String?
    @Published private(set) var adjustment = Adjustment()
    var outputRecipient: Recipient?
    var outputSender = false
    @Published var outputError: String?
    @Published var adjusting = false
    @Published var zoom = 1.0

    func correction(_ key: String) throws -> Adjustment {
        guard let store else { throw BookError("住所録を開けません。") }
        return try store.adjustment(for: key)
    }

    func firstPrintChoice(_ key: String) throws -> Adjustment? {
        guard let store, !key.isEmpty, try store.savedAdjustment(for:key) == nil,
              let value = try store.savedAdjustment(for:""), value.x != 0 || value.y != 0 else { return nil }
        return Adjustment(key:key,x:value.x,y:value.y)
    }

    func editOutputSource() {
        if outputSender { beginSender() }
        else if let entry = outputRecipient { begin(entry) }
    }

    func apply(_ value: Adjustment) throws {
        guard let store else { throw BookError("住所録を開けません。") }
        try store.saveAdjustment(value)
        adjustment = value
    }

    func movePreview(_ offset: Int) {
        guard let index = filtered.firstIndex(where: { $0.id == selection }),
              filtered.indices.contains(index + offset) else { return }
        selection = filtered[index + offset].id
    }

    private var store: Store?

    init(url: URL? = nil) {
        do {
            let db = try Store(url: url ?? Store.localURL())
            entries = try db.load()
            sender = try db.loadSender()
            checkedIDs = try db.loadTargets()
            history = try db.loadHistory()
            adjustment = try db.adjustment()
            store = db
            selection = entries.first?.id
        } catch { loadError = error.localizedDescription }
    }

    var printTargets: [Recipient] { entries.filter { checkedIDs.contains($0.id) } }
    var hiddenCount: Int { checkedIDs.count - filtered.filter { checkedIDs.contains($0.id) }.count }

    func setChecked(_ recipients: [Recipient], _ checked: Bool) {
        guard let store, !recipients.isEmpty else { return }
        do {
            checkedIDs = try store.setTargets(recipients.map(\.id), checked: checked)
        } catch { targetError = error.localizedDescription }
    }

    var filtered: [Recipient] { entries.filter { $0.matches(query) } }
    var selected: Recipient? { filtered.first { $0.id == selection } }

    func beginSender() {
        senderDraft = sender
        senderError = nil
        editingSender = true
    }

    func closeSender() {
        editingSender = false
        senderDraft = sender
        senderError = nil
    }

    func saveSender() {
        guard let store else { return }
        do {
            sender = try store.saveSender(senderDraft)
            closeSender()
        } catch { senderError = error.localizedDescription }
    }

    func begin(_ recipient: Recipient = Recipient()) {
        draft = Draft(recipient)
        editError = nil
        editing = true
    }

    func cancel() {
        editing = false
        editError = nil
    }

    func save() {
        guard let store, editing else { return }
        do {
            let (id, updated) = try store.save(draft.result)
            entries = updated
            selection = id
            if selected == nil { query = "" }
            cancel()
        } catch { editError = error.localizedDescription }
    }

    func confirmDelete() {
        guard let store, let target = deleting else { return }
        defer { deleting = nil }
        do {
            entries = try store.delete(target.id)
            checkedIDs.remove(target.id)
            selection = filtered.first?.id
        } catch { deleteError = error.localizedDescription }
    }
}

extension BookModel {
    func readCSV(from url: URL?) {
        guard let url else { return }
        do {
            review = try AddressCSV.review(Data(contentsOf: url), filename: url.lastPathComponent, existing: entries)
        } catch {
            csvError = error.localizedDescription
        }
    }

    func exportCSV(to url: URL?) {
        guard let url else { return }
        do {
            try AddressCSV.export(entries).write(to: url, options: .atomic)
            csvStatus = "\(entries.count)件を書き出しました"
        } catch {
            csvError = error.localizedDescription
        }
    }

    func cancelCSV() {
        review = nil
        importError = nil
    }

    func confirmCSV() {
        guard let store, let review else { return }
        let additions = review.chosen
        guard !additions.isEmpty else { return }
        do {
            let updated = try store.appendCSV(additions)
            entries = updated
            if selection == nil { selection = filtered.first?.id }
            csvStatus = "\(additions.count)件を取り込みました"
            cancelCSV()
        } catch {
            importError = error.localizedDescription
        }
    }
}

extension BookModel {
    // Called with the submitted snapshot after a successful production print job.
    func recordSubmittedPrint(_ recipients: [Recipient], at date: Date = Date()) {
        guard let store, !recipients.isEmpty else { return }
        do {
            history = try store.appendHistory(recipients, at: date)
        } catch {
            historyError = "送付記録を保存できません。印刷は送信済みです。\n" + error.localizedDescription
        }
    }

    func deleteHistory(_ record: PrintRecord) {
        guard let store else { return }
        do {
            history = try store.deleteHistory(record.id)
        } catch {
            historyDeleteError = "送付記録を削除できません。\n" + error.localizedDescription
        }
    }
}
