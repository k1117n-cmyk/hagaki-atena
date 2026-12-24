import Foundation

@main
@MainActor
struct PostalTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw BookError("FAIL " + message) }
        print("PASS " + message)
    }

    static func main() async throws {
        let bundle = URL(fileURLWithPath: CommandLine.arguments[1])
        let cache = URL(fileURLWithPath: CommandLine.arguments[2])
        let directory = PostalDirectory(bundledURL: bundle, cacheURL: cache)
        try Data("invalid".utf8).write(to: cache)
        await directory.load()
        try check(directory.dataset?.entries.count == 120725, "全国版と不正キャッシュからの復旧")
        try check(directory.dataset?.date == "2026-11-24", "ZIP内の作成日")
        let tokyo = directory.candidates(for: "1000001")
        try check(tokyo.map(\.address) == ["東京都千代田区千代田"], "東京都千代田区千代田")
        try check(directory.candidates(for: "０６０－００００").map(\.address) == ["北海道札幌市中央区"],
                  "先頭ゼロ、全角、掲載がない場合")
        try check(directory.candidates(for: "9999999").isEmpty, "未登録の郵便番号")
        try check(directory.candidates(for: "1006890").map(\.address) == ["東京都千代田区大手町ＪＡビル"],
                  "ビル名が町域の番号は住所欄へ補完")
        try check(directory.candidates(for: "3060433").map(\.address) == ["茨城県猿島郡境町"],
                  "市区町村の次に番地がくる場合")
        let multiple = directory.dataset!.entries.first { $0.value.count > 1 }!
        try check(directory.candidates(for: multiple.key).count > 1, "複数町域")
        let state = PostalFieldState()
        var address = ""
        var postal = state.input("1000001", previous: "100000", address: &address, candidates: tokyo)
        try check(postal == "100-0001" && address == tokyo[0].address, "ハイフンと自動入力")
        postal = state.input(multiple.key, previous: postal, address: &address, candidates: multiple.value)
        try check(address.isEmpty, "複数町域では自動選択せず古い自動入力を消去")
        address = state.select(multiple.value[0])
        try check(address == multiple.value[0].address, "候補の選択")
        address += "1-2-3"
        postal = state.input("1000001", previous: postal, address: &address, candidates: tokyo)
        try check(address.hasSuffix("1-2-3"), "手入力した住所の保護")
        try check(PostalFieldState.display("０１２３４５６") == "012-3456", "全角の整形")
        try check(PostalFieldState.display("0123") == "0123", "入力途中")
        try check(PostalFieldState.display("01234567") == "01234567", "不正な桁数を勝手に切り捨てない")
        try FileManager.default.removeItem(at: cache)
        try FileManager.default.copyItem(at: bundle, to: cache)
        let reloaded = PostalDirectory(bundledURL: nil, cacheURL: cache)
        await reloaded.load()
        try check(reloaded.dataset?.date == directory.dataset?.date && reloaded.lastUpdated != nil,
                  "保存したデータの再読み込み")
        // Exercise the actual ZIP loader's two size limits, using synthetic ZIPs.
        let folder = cache.deletingLastPathComponent()
        let oversized = folder.appendingPathComponent("oversized.zip")
        try Data(count: 8_000_001).write(to: oversized)
        do {
            _ = try PostalDataset.load(oversized)
            throw BookError("FAIL ZIP容量上限")
        } catch let error as BookError {
            try check(error.message == "郵便番号データのZIP容量が大きすぎます。", "ZIP容量上限")
        }
        let csv = folder.appendingPathComponent("utf_ken_all.csv")
        try Data(count: 32_000_001).write(to: csv)
        let expanded = folder.appendingPathComponent("expanded.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-j", expanded.path, csv.path]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw BookError("容量試験のZIP作成に失敗") }
        do {
            _ = try PostalDataset.load(expanded)
            throw BookError("FAIL 展開CSV容量上限")
        } catch let error as BookError {
            try check(error.message == "郵便番号データの容量が大きすぎます。", "展開CSV容量上限")
        }

        let before = try Data(contentsOf: cache)
        var oldData = before
        // The local ZIP header's DOS date is the date used by PostalDataset.load.
        let oldDate = (2025 - 1980) * 512 + 12 * 32 + 24
        oldData[12] = UInt8(oldDate & 255)
        oldData[13] = UInt8(oldDate >> 8)
        let oldFile = folder.appendingPathComponent("old.zip")
        try oldData.write(to: oldFile)
        let old = try PostalDataset.load(oldFile)
        let staleBytes = oldData
        await directory.update { (staleBytes, old) }
        try check(directory.message.contains("現在のデータより古いため") &&
                  directory.dataset?.date == "2026-11-24", "古いデータの更新拒否")
        let afterStale = try Data(contentsOf: cache)
        try check(before == afterStale, "旧日付拒否後の保存ZIP保持")
        if CommandLine.arguments.contains("--online") {
            await directory.update()
            try check(directory.message == "郵便番号データを更新しました。", directory.message)
            let afterUpdate = PostalDirectory(bundledURL: nil, cacheURL: cache)
            await afterUpdate.load()
            try check(afterUpdate.dataset?.date == directory.dataset?.date, "取得データの再起動相当の読み込み")
        } else if CommandLine.arguments.contains("--offline") {
            let before = try Data(contentsOf: cache)
            // Deterministic failure injection: no external request is made here.
            await directory.update { throw URLError(.notConnectedToInternet) }
            try check(directory.message.hasPrefix("更新できませんでした。") &&
                      directory.dataset?.date == "2026-11-24", "通信失敗時に旧データを保持")
            let after = try Data(contentsOf: cache)
            try check(before == after, "通信失敗時に保存データを変更しない")
        }
    }
}
