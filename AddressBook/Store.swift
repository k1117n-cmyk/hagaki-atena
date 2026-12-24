import Foundation
import SQLite3

final class Store {
    static func localURL() throws -> URL {
        #if DEVELOPER_PRINT
        let directory = "HagakiAtenaDeveloper"
        #else
        let directory = "HagakiAtena"
        #endif
        return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent(directory, isDirectory: true)
            .appendingPathComponent("addressbook.sqlite3")
    }

    private let db: OpaquePointer
    private static let version = "4"

    init(url: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing = files.fileExists(atPath: url.path)
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | (existing ? 0 : SQLITE_OPEN_CREATE)
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw BookError("住所録を開けません。保存場所とアクセス権を確認してください。")
        }
        db = handle
        sqlite3_busy_timeout(db, 1500)
        try execute("PRAGMA foreign_keys = ON")
        if !existing {
            try transaction {
                try execute("""
                    CREATE TABLE recipients(
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        kind TEXT NOT NULL CHECK(kind IN ('個人','組織')),
                        postal TEXT NOT NULL CHECK(length(postal)=7),
                        address TEXT NOT NULL CHECK(address<>''),
                        building TEXT NOT NULL, company TEXT NOT NULL, department TEXT NOT NULL,
                        role TEXT NOT NULL, notes TEXT NOT NULL,
                        created_at TEXT NOT NULL, updated_at TEXT NOT NULL)
                    """)
                try execute("""
                    CREATE TABLE recipient_names(
                        recipient_id INTEGER NOT NULL REFERENCES recipients(id) ON DELETE CASCADE,
                        position INTEGER NOT NULL CHECK(position BETWEEN 1 AND 3),
                        surname TEXT NOT NULL, given_name TEXT NOT NULL, honorific TEXT NOT NULL,
                        PRIMARY KEY(recipient_id,position))
                    """)
                try createSettings()
                try createTargets()
            }
        }
        guard [["1"], ["2"], ["3"], [Self.version]].contains(try rows("PRAGMA user_version").first ?? []),
              try rows("PRAGMA quick_check") == [["ok"]],
              try rows("PRAGMA foreign_key_check").isEmpty else {
            throw BookError("住所録の形式またはバージョンを確認できません。")
        }
    }

    deinit { sqlite3_close(db) }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func failure() -> BookError {
        BookError("住所録の読み書きに失敗しました（SQLite \(sqlite3_extended_errcode(db))）。")
    }

    private func execute(_ sql: String, _ values: [String] = []) throws {
        _ = try rows(sql, values)
    }

    private func rows(_ sql: String, _ values: [String] = []) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let status = value.withCString {
                sqlite3_bind_text(statement, Int32(i+1), $0, Int32(value.utf8.count),
                                  unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            guard status == SQLITE_OK else { throw failure() }
        }
        var result = [[String]]()
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let row = try (0..<sqlite3_column_count(statement)).map { column -> String in
                    guard let bytes = sqlite3_column_text(statement, column),
                          let value = String(bytes: UnsafeBufferPointer(start: bytes,
                              count: Int(sqlite3_column_bytes(statement, column))), encoding: .utf8)
                    else { throw BookError("住所録に読み取れない項目があります。") }
                    return value
                }
                result.append(row)
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    func load() throws -> [Recipient] {
        let data = try rows("""
            SELECT r.id,kind,postal,address,building,company,department,role,notes,
                   position,surname,given_name,honorific
            FROM recipients r LEFT JOIN recipient_names n ON n.recipient_id=r.id
            ORDER BY r.id,position
            """)
        var people = [Recipient]()
        for row in data {
            guard let id = Int64(row[0]), id > 0, let kind = Kind(rawValue: row[1]) else {
                throw BookError("宛先の番号または種別が不正です。")
            }
            if people.last?.id != id {
                people.append(Recipient(id: id, kind: kind, postal: row[2], address: row[3],
                    building: row[4], company: row[5], department: row[6], role: row[7],
                    notes: row[8], names: []))
            }
            let index = people.count - 1
            guard Int(row[9]) == people[index].names.count + 1 else {
                throw BookError("住所録の連名の順序が不正です。")
            }
            people[index].names.append(Name(surname: row[10], given: row[11], title: row[12],
                                             omitted: row[9] != "1" && row[10].isEmpty))
        }
        for person in people {
            guard try person.validated() == person else { throw BookError("住所録の保存形式が不正です。") }
        }
        return people
    }

    // Return the committed snapshot so the UI never shows a partially saved family.
    func save(_ draft: Recipient) throws -> (Int64, [Recipient]) {
        let r = try draft.validated()
        return try transaction {
            let id = try write(r)
            return (id, try load())
        }
    }

    func appendCSV(_ entries: [Recipient]) throws -> [Recipient] {
        try transaction {
            for entry in entries {
                guard entry.id == 0 else { throw BookError("CSVに内部IDは指定できません。") }
                _ = try write(entry.validated())
            }
            return try load()
        }
    }

    private func write(_ r: Recipient) throws -> Int64 {
        let values = [r.kind.rawValue,r.postal,r.address,r.building,r.company,r.department,r.role,r.notes]
        let id: Int64
        if r.id == 0 {
            try execute("""
                INSERT INTO recipients(kind,postal,address,building,company,department,role,notes,created_at,updated_at)
                VALUES(?,?,?,?,?,?,?,?,CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)
                """, values)
            id = sqlite3_last_insert_rowid(db)
        } else {
            id = r.id
            try execute("""
                UPDATE recipients SET kind=?,postal=?,address=?,building=?,company=?,department=?,
                role=?,notes=?,updated_at=CURRENT_TIMESTAMP WHERE id=?
                """, values + [String(id)])
            try checkChange()
            try execute("DELETE FROM recipient_names WHERE recipient_id=?", [String(id)])
        }
        for (i, n) in r.names.enumerated() {
            try execute("""
                INSERT INTO recipient_names(recipient_id,position,surname,given_name,honorific)
                VALUES(?,?,?,?,?)
                """, [String(id),String(i+1),n.surname,n.given,n.title])
        }
        return id
    }

    func delete(_ id: Int64) throws -> [Recipient] {
        try transaction {
            try execute("DELETE FROM recipients WHERE id=?", [String(id)])
            try checkChange()
            return try load()
        }
    }

    private func checkChange() throws {
        guard sqlite3_changes(db) == 1 else { throw BookError("対象の宛先が見つかりません。") }
    }
}

extension Store {
    private func createSettings() throws {
        try execute("""
            CREATE TABLE settings(
                id INTEGER PRIMARY KEY CHECK(id=1),
                enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
                postal TEXT NOT NULL, address TEXT NOT NULL, building TEXT NOT NULL,
                surname TEXT NOT NULL, given TEXT NOT NULL,
                secondSurname TEXT NOT NULL, secondGiven TEXT NOT NULL,
                thirdSurname TEXT NOT NULL, thirdGiven TEXT NOT NULL)
            """)
        try execute("PRAGMA user_version = 2")
    }

    private func hasSenderNameSelection() throws -> Bool {
        try rows("SELECT name FROM pragma_table_info('settings') WHERE name = 'nameSelection'") == [["nameSelection"]]
    }

    func loadSender() throws -> Sender {
        // Leave version 1 databases untouched until the first explicit save.
        if try rows("PRAGMA user_version") == [["1"]] { return Sender() }
        let selectionColumn = try hasSenderNameSelection() ? "nameSelection" : "'all'"
        let data = try rows("""
            SELECT id,enabled,postal,address,building,surname,given,
                   secondSurname,secondGiven,thirdSurname,thirdGiven,\(selectionColumn) FROM settings
            """)
        guard let row = data.first else { return Sender() }
        guard data.count == 1, row[0] == "1", ["0","1"].contains(row[1]),
              let selection = SenderNameSelection(rawValue: row[11]) else {
            throw BookError("差出人設定を読み取れません。")
        }
        let sender = Sender(enabled: row[1] == "1", postal: row[2], address: row[3],
                            building: row[4], surname: row[5], given: row[6],
                            secondSurname: row[7], secondGiven: row[8],
                            thirdSurname: row[9], thirdGiven: row[10], nameSelection: selection)
        guard try sender.validated() == sender else { throw BookError("差出人設定が不正です。") }
        return sender
    }

    func saveSender(_ draft: Sender) throws -> Sender {
        let s = try draft.validated()
        return try transaction {
            if try rows("PRAGMA user_version") == [["1"]] { try createSettings() }
            if try !hasSenderNameSelection() {
                try execute("ALTER TABLE settings ADD COLUMN nameSelection TEXT NOT NULL DEFAULT 'all'")
            }
            try execute("""
                INSERT OR REPLACE INTO settings(id,enabled,postal,address,building,surname,given,
                    secondSurname,secondGiven,thirdSurname,thirdGiven,nameSelection) VALUES(1,?,?,?,?,?,?,?,?,?,?,?)
                """, [s.enabled ? "1" : "0", s.postal, s.address, s.building, s.surname, s.given,
                      s.secondSurname, s.secondGiven, s.thirdSurname, s.thirdGiven, s.nameSelection.rawValue])
            return try loadSender()
        }
    }
}

extension Store {
    private func createTargets() throws {
        try execute("""
            CREATE TABLE print_targets(
                recipient_id INTEGER PRIMARY KEY REFERENCES recipients(id) ON DELETE CASCADE)
            """)
        try execute("PRAGMA user_version = 3")
    }

    private func needsTargets() throws -> Bool {
        let version = try rows("PRAGMA user_version")
        return version == [["1"]] || version == [["2"]]
    }

    private func ensureTargets() throws {
        if try needsTargets() {
            if try rows("PRAGMA user_version") == [["1"]] { try createSettings() }
            try createTargets()
        }
    }

    func loadTargets() throws -> Set<Int64> {
        if try needsTargets() { return [] }
        return Set(try rows("SELECT recipient_id FROM print_targets").map { row in
            guard let id = Int64(row[0]) else { throw BookError("印刷対象を読み取れません。") }
            return id
        })
    }

    func setTargets(_ ids: [Int64], checked: Bool) throws -> Set<Int64> {
        try transaction {
            try ensureTargets()
            let sql = checked
                ? "INSERT OR IGNORE INTO print_targets(recipient_id) VALUES(?)"
                : "DELETE FROM print_targets WHERE recipient_id=?"
            for id in ids { try execute(sql, [String(id)]) }
            return try loadTargets()
        }
    }
}

struct PrintRecord: Identifiable, Equatable {
    let id: Int64
    let printedAt: Date
    let recipientID: Int64
    let addressee: String
}

extension Store {
    func loadHistory() throws -> [PrintRecord] {
        guard try rows("PRAGMA user_version") == [[Self.version]] else { return [] }
        return try rows("""
            SELECT id,printed_ms,recipient_id,addressee FROM print_history
            ORDER BY printed_ms DESC,recipient_id ASC,id DESC
            """).map { row in
            guard let id = Int64(row[0]), let ms = Int64(row[1]), let recipient = Int64(row[2]) else {
                throw BookError("送付記録を読み取れません。")
            }
            return PrintRecord(id: id, printedAt: Date(timeIntervalSince1970: Double(ms)/1000),
                               recipientID: recipient, addressee: row[3])
        }
    }

    func appendHistory(_ recipients: [Recipient], at date: Date) throws -> [PrintRecord] {
        try transaction {
            // Migrate only on first write. No foreign key: history outlives the address.
            if try rows("PRAGMA user_version") != [[Self.version]] {
                try ensureTargets()
                try execute("""
                    CREATE TABLE print_history(
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        printed_ms INTEGER NOT NULL, recipient_id INTEGER NOT NULL CHECK(recipient_id>0),
                        addressee TEXT NOT NULL CHECK(addressee<>''))
                    """)
                try execute("PRAGMA user_version = " + Self.version)
            }
            let ms = String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
            for recipient in recipients {
                let names = recipient.names.flatMap { [$0.full, $0.title] }
                let label = ([recipient.company, recipient.department, recipient.role] + names)
                    .filter { !$0.isEmpty }.joined(separator: "　")
                try execute("INSERT INTO print_history(printed_ms,recipient_id,addressee) VALUES(?,?,?)",
                            [ms, String(recipient.id), label])
            }
            return try loadHistory()
        }
    }

    func deleteHistory(_ id: Int64) throws -> [PrintRecord] {
        try transaction {
            try execute("DELETE FROM print_history WHERE id=?", [String(id)])
            guard sqlite3_changes(db) == 1 else { throw BookError("送付記録が見つかりません。") }
            return try loadHistory()
        }
    }
}

// Integer tenths of a millimetre. The empty key stores the adjustment made before printer selection.
struct Adjustment: Equatable {
    var key = ""
    var x = 0
    var y = 0
    var display: String { String(format: "左右 %+.1f mm　上下 %+.1f mm", Double(x)/10, Double(y)/10) }
    var condition: String { key.isEmpty ? "プリンター未選択" : key }
}

extension Store {
    func adjustment(for key: String? = nil) throws -> Adjustment {
        try savedAdjustment(for: key) ?? Adjustment(key: key ?? "")
    }

    func savedAdjustment(for key: String?) throws -> Adjustment? {
        guard !(try rows("SELECT name FROM sqlite_master WHERE type='table' AND name='print_calibrations'")).isEmpty else { return nil }
        let filter = key == nil ? "active=1" : "condition_key=?"
        let result = try rows("SELECT condition_key,x,y FROM print_calibrations WHERE profile=? AND " + filter,
                              [profileID] + (key.map { [$0] } ?? []))
        guard let row = result.first else { return nil }
        guard result.count == 1, let x = Int(row[1]), let y = Int(row[2]),
              (-50...50).contains(x), (-50...50).contains(y) else { throw BookError("補正値が不正です。") }
        return Adjustment(key: row[0], x: x, y: y)
    }

    func saveAdjustment(_ value: Adjustment) throws {
        guard (-50...50).contains(value.x), (-50...50).contains(value.y) else { throw BookError("補正範囲は±5.0mmです。") }
        try transaction {
            try execute("""
                CREATE TABLE IF NOT EXISTS print_calibrations(
                    profile TEXT NOT NULL, condition_key TEXT NOT NULL, x INTEGER NOT NULL, y INTEGER NOT NULL,
                    active INTEGER NOT NULL, PRIMARY KEY(profile,condition_key))
                """)
            try execute("UPDATE print_calibrations SET active=0 WHERE active=1")
            try execute("INSERT OR REPLACE INTO print_calibrations VALUES(?,?,?,?,1)",
                        [profileID,value.key,String(value.x),String(value.y)])
        }
    }
}
