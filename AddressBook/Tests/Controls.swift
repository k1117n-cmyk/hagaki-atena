import SwiftUI
import ApplicationServices

// Use only a private store and the views' own action handlers, without system input events.
@main
@MainActor
struct Controls {
    static func verifyPrintConditions() throws {
        let info = try postcardSettings()
        let settings = PMPrintSettings(info.pmPrintSettings())
        var duplex: PMDuplexMode = 0
        try verify(PMGetDuplex(settings,&duplex) == noErr && duplex == PMDuplexMode(kPMDuplexNone))
        print("PASS ダイアログ直前の片面初期値",duplex)
        func reject(_ expected: String, configure: (PMPrintSettings) throws -> Void) throws {
            let test = try postcardSettings()
            let pm = PMPrintSettings(test.pmPrintSettings())
            try configure(pm)
            test.updateFromPMPrintSettings()
            do {
                _ = try validateSettings(test,count:3)
                throw BookError("不正な印刷条件を受理")
            } catch let error as BookError {
                print("確認したエラー",error.message)
                try verify(error.message == expected)
            }
        }
        let twoSided = "「両面」をオフにして、片面印刷にしてください。"
        let copies = "部数を1部にしてください。"
        let range = "ページ範囲で「すべて」を選択してください。"
        try reject(twoSided) { try verify(PMSetDuplex($0,PMDuplexMode(kPMDuplexNoTumble)) == noErr) }
        try reject(copies) { try verify(PMSetCopies($0,2,false) == noErr) }
        try reject(range) { try verify(PMSetFirstPage($0,2,false) == noErr) }
        try reject(range) { try verify(PMSetLastPage($0,2,false) == noErr) }
        try reject(twoSided + "\n" + copies) {
            try verify(PMSetDuplex($0,PMDuplexMode(kPMDuplexTumble)) == noErr)
            try verify(PMSetCopies($0,3,false) == noErr)
        }
        print("PASS 両面・部数・範囲・複数違反は該当項目だけ表示")
    }

    static func settle() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.55))
    }

    static func snapshot(_ window: NSWindow, _ name: String, sheet: Bool = false) throws {
        settle()
        guard let view = (sheet ? window.attachedSheet : window)?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw BookError("画面を取得できません " + name)
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let path = URL(fileURLWithPath:CommandLine.arguments[2]).appendingPathComponent(name + ".png")
        try rep.representation(using: .png, properties: [:])!.write(to: path)
        print("PASS", name, view.bounds)
    }

    // Local events in the fixture window only. Coordinates are in points from the top left.
    static func click(_ window: NSWindow, _ x: CGFloat, _ y: CGFloat, _ title: String) throws {
        let target = window.attachedSheet ?? window
        guard let view = target.contentView else { throw BookError("画面なし") }
        target.makeKey()
        let point = view.convert(NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height-y), to: nil)
        print("CLICK", title, point, target.frame.size, target.isKeyWindow)
        fflush(stdout)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with:type, location:point, modifierFlags:[], timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:target.windowNumber, context:nil,eventNumber:0,clickCount:1,pressure:1)!
        }
        let down = event(.leftMouseDown)
        let up = event(.leftMouseUp)
        NSApp.postEvent(up, atStart: true)
        NSApp.sendEvent(down)
        if let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode:.default, dequeue:true) { NSApp.sendEvent(up) }
        settle()
    }

    static func enterPostal(_ window: NSWindow, _ y: CGFloat, _ value: String) throws {
        try click(window, 495, y, "郵便番号入力")
        guard let editor = window.attachedSheet?.firstResponder as? NSTextView else {
            throw BookError("郵便番号の入力欄にフォーカスできません")
        }
        for digit in value {
            editor.insertText(String(digit), replacementRange: NSRange(location: NSNotFound, length: 0))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        settle()
        try verify(editor.string == PostalFieldState.display(value))
    }

    static func run(_ directory: PostalDirectory) async throws {

        let settingsWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 250),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.contentView = NSHostingView(rootView: PostalSettings(directory: directory))
        settingsWindow.center()
        settingsWindow.makeKeyAndOrderFront(nil)
        try snapshot(settingsWindow, "postal-settings")
        try verify(directory.dataset?.date == "2026-11-24")
        print("PASS 郵便番号設定画面を表示")
        if CommandLine.arguments.contains("--postal-settings-online") {
            try click(settingsWindow, 100, 143, "郵便番号データを更新")
            let deadline = Date().addingTimeInterval(65)
            while directory.message.isEmpty && Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            print("設定更新結果", directory.message)
            try verify(directory.message == "郵便番号データを更新しました。" && directory.lastUpdated != nil)
            try snapshot(settingsWindow, "postal-settings-updated")
            print("PASS 郵便番号設定画面の更新操作")
        }
        settingsWindow.close()

        let book = BookModel(url:URL(fileURLWithPath:CommandLine.arguments[1]))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:700),
                              styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
        let csv = folder.appendingPathComponent("架空の住所録.csv")
        var allow = false
        window.contentView = NSHostingView(rootView:BookView(book:book, postalDirectory:directory,
            openCSV: { allow ? csv : nil }, saveCSV: { allow ? csv : nil }))
        window.center()
        window.alphaValue = 0.85
        window.makeKeyAndOrderFront(nil)
        try snapshot(window,"empty")
        try click(window,955,23,"差出人設定")
        try verify(book.editingSender && !book.senderDraft.enabled)
        book.senderDraft.surname = "取消"
        settle()
        try click(window,440,489,"差出人取消")
        try verify(!book.editingSender && book.sender == Sender())
        try click(window,955,23,"差出人再表示")
        try verify(book.senderDraft == Sender())
        try enterPostal(window, 126, "1000001")
        try verify(book.senderDraft.postal == "100-0001" && book.senderDraft.address == "東京都千代田区千代田")
        try snapshot(window,"sender-postal",sheet:true)
        print("PASS 差出人の郵便番号入力")
        book.senderDraft = Sender()
        settle()
        try click(window,430,31,"差出人印刷オン")
        try click(window,515,489,"未入力を拒否")
        try verify(book.senderError != nil && book.editingSender)
        book.senderDraft = Sender(enabled:true, postal:"0123456", address:"架空県見本市",
            surname:"試験", given:"太郎", secondGiven:"花子", thirdSurname:"見本", thirdGiven:"一郎")
        settle()
        try click(window,515,489,"差出人保存")
        try verify(!book.editingSender && book.sender.enabled)
        try click(window,955,23,"保存内容を表示")
        try snapshot(window,"sender",sheet:true)
        book.senderDraft.nameSelection = .second
        settle()
        try click(window,440,489,"差出人を閉じる")
        try verify(book.sender.nameSelection == .all)
        try click(window,955,23,"差出人個人を選ぶ")
        book.senderDraft.nameSelection = .second
        settle()
        try click(window,515,489,"差出人個人を保存")
        let reopened = BookModel(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        try verify(!book.editingSender && reopened.sender.nameSelection == .second &&
                   reopened.sender.secondGiven == "花子" && reopened.sender.thirdGiven == "一郎")
        print("PASS 差出人設定の確定とキャンセル")
        try clickTests(window,book)
        try click(window,60,160,"CSV読み込み・ファイル選択取消")
        try click(window,180,160,"CSV書き出し・保存先選択取消")
        try verify(book.review == nil && !FileManager.default.fileExists(atPath:csv.path))
        allow = true
        let person = Recipient(postal:"0123456",address:"架空県見本町",names:[Name(surname:"試験",given:"一郎")])
        book.begin(person)
        book.save()
        settle()
        try click(window,180,160,"CSV書き出し")
        try verify(try Data(contentsOf:csv) == AddressCSV.export([person]))
        var other = person
        other.names[0].given = "花子"
        var bad = person
        bad.postal = "123"
        try AddressCSV.export([person,other,bad]).write(to:csv)
        try click(window,60,160,"CSV読み込み")
        try snapshot(window,"csv-review",sheet:true)
        try verify(book.review?.selected == [3])
        try click(window,536,512,"取り込み取消")
        try verify(book.entries.count == 1 && book.review == nil)
        try click(window,60,160,"CSV再読み込み")
        try click(window,24,161,"重複候補も選択")
        try verify(book.review?.selected == [2,3])
        try click(window,610,512,"取り込み確定")
        try verify(book.review == nil && book.entries.map { $0.names[0].given } == ["一郎","一郎","花子"])
        print("PASS CSVの選択・確定とキャンセル")
        try snapshot(window,"targets")
        book.selection = book.entries[0].id
        settle()
        try click(window,625,139,"プレビュー次へ")
        try verify(book.selected == book.entries[1] && book.checkedIDs.isEmpty)
        try click(window,566,139,"プレビュー前へ")
        try verify(book.selected == book.entries[0])
        print("PASS プレビューでチェックを変えず前後移動")
        try click(window,850,23,"印刷位置調整")
        try verify(book.adjusting)
        try snapshot(window,"adjustment",sheet:true)
        guard let panel = window.attachedSheet?.contentView else { throw BookError("補正画面なし") }
        let h = panel.bounds.height
        try click(window,155,203,"左右補正+0.1")
        try click(window,345,h-35,"補正取消")
        try verify(!book.adjusting && book.adjustment == Adjustment())
        try click(window,850,23,"再度調整")
        try click(window,155,203,"左右補正+0.1")
        try click(window,440,h-35,"補正確定")
        try verify(!book.adjusting && book.adjustment == Adjustment(x:1))
        print("PASS 補正の確定と取消")
        try click(window,30,294,"1件を選択")
        try verify(book.checkedIDs == [book.entries[0].id])
        try click(window,46,211,"全件選択")
        try verify(book.checkedIDs.count == 3)
        try snapshot(window,"checked")
        book.query = "花子"
        settle()
        try click(window,174,237,"検索結果を解除")
        try verify(book.checkedIDs.count == 2 && book.hiddenCount == 2)
        try snapshot(window,"hidden")
        try click(window,64,237,"検索結果を選択")
        try verify(book.checkedIDs.count == 3)
        try click(window,115,211,"全件解除")
        try verify(book.checkedIDs.isEmpty)
        print("PASS 印刷対象の個別・全件・検索結果操作")
        let personToPrint = book.entries[0]
        book.setChecked([personToPrint],true)
        let saved = folder.appendingPathComponent("宛名.pdf")
        book.exportPages(printing:true,choose:{ _,_ in nil })
        book.exportPages(printing:false,confirm:{ _ in .alertSecondButtonReturn },destination:{ _ in saved })
        book.exportPages(printing:false,confirm:{ _ in .alertFirstButtonReturn },destination:{ _ in nil })
        try verify(!FileManager.default.fileExists(atPath:saved.path) && book.outputError == nil && book.history.isEmpty)
        book.exportPages(printing:false,confirm:{ $0.messageText.contains("非表示1件") ? .alertFirstButtonReturn : .alertSecondButtonReturn },destination:{ _ in saved })
        try verify(FileManager.default.fileExists(atPath:saved.path) && book.outputError == nil && book.history.isEmpty)
        print("PASS 印刷取消・PDF確認取消・保存先取消と確定（応答を模擬）")
        let key = "架空プリンター"
        let zero = Adjustment(key:key)
        let inherited = try book.firstPrintChoice(key)
        try verify(inherited == Adjustment(key:key,x:1))
        try verify(book.confirmedOffset(.alertFirstButtonReturn,saved:zero,alternative:inherited) == inherited)
        try verify(book.confirmedOffset(.alertSecondButtonReturn,saved:zero,alternative:inherited) == zero)
        try verify(book.confirmedOffset(.alertThirdButtonReturn,saved:zero,alternative:inherited) == nil)
        for proof in [DeveloperPage.marks,.address] {
            var offered = false
            book.exportPages(printing:true,proof:proof,choose:{ count,printing in
                guard count == 1 && printing else { throw BookError("試し刷りの条件") }
                return (try postcardSettings(),key)
            },confirm:{ alert in
                offered = alert.informativeText.contains("はがきの表裏と上下") &&
                    alert.messageText.contains(proof.title) && alert.buttons.count == 3
                return .alertThirdButtonReturn
            })
            try verify(offered && book.outputError == nil && book.history.isEmpty && book.adjustment.key.isEmpty)
            book.exportPages(printing:true,proof:proof,choose:{ count,_ in
                let invalid = try postcardSettings()
                invalid.scalingFactor = 0.9
                return (invalid,try validateSettings(invalid,count:count))
            },confirm:{ _ in .alertThirdButtonReturn })
            try verify(book.outputError?.contains("倍率") == true && book.history.isEmpty)
            book.outputError = nil
        }
        print("PASS 開発者2ページの給紙案内・取消・倍率拒否・履歴なし")
        try book.apply(zero)
        try verify(try book.firstPrintChoice(key) == nil)
        try book.apply(Adjustment(key:key,x:3))
        try verify(try book.firstPrintChoice(key) == nil && book.correction(key).x == 3)
        print("PASS 未選択補正・0mm・取消と保存済み優先")
        var broken = personToPrint
        broken.address = String(repeating:"町",count:150)
        do {
            _ = try book.pages(for:[broken],using:book.adjustment,identifyError:true)
            throw BookError("長文を受理")
        } catch let error as BookError where error.message.contains("住所") {}
        book.editOutputSource()
        try verify(book.editing && book.draft.record == broken)
        book.cancel()
        settle()
        print("PASS 非表示宛先の出力エラーから該当編集画面に復帰")
        let invalid = try postcardSettings()
        invalid.scalingFactor = 0.9
        do {
            _ = try validateSettings(invalid,count:1)
            throw BookError("縮小を受理")
        } catch let e as BookError where e.message == "倍率を100%にしてください。" {}
        print("PASS 90%の設定を拒否")
        try verifyPrintConditions()
        let samples = try book.pages(for: [personToPrint],using: book.adjustment,printable: page)
        let job = JobView(samples + samples)
        var range = NSRange()
        try verify(job.knowsPageRange(&range) && range == NSRange(location:1,length:2) &&
                   job.rectForPage(2).minY == page.height)
        do {
            _ = try book.pages(for:[personToPrint],using:book.adjustment,printable:.zero)
            throw BookError("印字範囲外を受理")
        } catch let e as BookError where e.message.contains("印字可能範囲") {}
        do {
            try book.submit([personToPrint]) { false }
            throw BookError("送信失敗を正常終了として扱った")
        }
        catch let e as BookError where e.message.contains("送信に失敗") {}
        try verify(book.history.isEmpty)
        try book.submit([personToPrint]) { true }
        try verify(book.history.count == 1 && book.history[0].recipientID == personToPrint.id)
        book.deleteHistory(book.history[0])
        print("PASS ページ範囲・印字領域外拒否・模擬送信失敗と成功")
        book.setChecked([personToPrint], true)
        book.recordSubmittedPrint([personToPrint], at: Date(timeIntervalSince1970: 1798160400))
        book.recordSubmittedPrint([personToPrint], at: Date(timeIntervalSince1970: 1798164000))
        let original = book.history
        try click(window,1045,23,"送付記録")
        guard let history = NSApp.windows.first(where: { $0.title == "送付記録" && $0.isVisible }) else {
            throw BookError("送付記録の別ウィンドウなし")
        }
        try snapshot(history,"history")
        try click(history,100,103,"古い記録を選択")
        try click(history,635,413,"送付記録の削除確認")
        try snapshot(history,"confirm-history",sheet:true)
        try click(history,70,109,"送付記録の削除取消")
        try verify(history.attachedSheet == nil && book.history == original)
        try click(history,635,413,"送付記録の削除再確認")
        try verify(history.attachedSheet != nil)
        try click(history,190,109,"送付記録の削除確定")
        try verify(book.history == [original[0]] && book.checkedIDs == [personToPrint.id])
        print("PASS 送付記録の別窓・削除取消・確定")
    }

    static func clickTests(_ window: NSWindow,_ book: BookModel) throws {
        try click(window,458,76,"追加")
        try snapshot(window,"new",sheet:true)
        try click(window,441,570,"キャンセル")
        settle()
        try verify(!book.editing && book.entries.isEmpty && window.attachedSheet == nil)
        try click(window,458,76,"追加")
        settle()
        try enterPostal(window, 130, "0680546")
        try verify(book.draft.record.address.isEmpty)
        try snapshot(window, "postal-candidates", sheet: true)
        try click(window,441,570,"候補表示後の取消")
        try verify(!book.editing && book.entries.isEmpty)
        print("PASS 郵便番号の複数候補表示・取消")
        try click(window,458,76,"追加")
        settle()
        try enterPostal(window, 130, "1000001")
        try verify(book.draft.record.postal == "100-0001" && book.draft.record.address == "東京都千代田区千代田")
        try snapshot(window,"recipient-postal",sheet:true)
        print("PASS 宛先の郵便番号入力")
        try click(window, 495, 210, "番地追記")
        guard let addressEditor = window.attachedSheet?.firstResponder as? NSTextView else {
            throw BookError("住所入力欄にフォーカスできません")
        }
        addressEditor.setSelectedRange(NSRange(location: addressEditor.string.utf16.count, length: 0))
        addressEditor.insertText("1-2-3", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()
        try verify(book.draft.record.address == "東京都千代田区千代田1-2-3")
        print("PASS 宛先の番地追記")
        book.draft.record.postal = "０１２－３４５６"
        book.draft.record.address = "架空県試験町"
        book.draft.personal = [Name(surname:"見本",given:"一郎"),Name(given:"花子", omitted:true)]
        settle()
        try click(window,518,570,"保存")
        try snapshot(window,"saved")
        try verify(book.selected?.names.count == 2)
        try click(window,986,91,"編集")
        try verify(book.editing)
        book.draft.record.address = "取消"
        settle()
        try click(window,441,570,"キャンセル")
        settle()
        try verify(book.selected?.address == "架空県試験町")
        try click(window,986,91,"編集")
        try verify(book.editing)
        settle()
        book.draft.personal.removeLast()
        book.draft.record.address = "架空県編集町"
        try snapshot(window,"edit",sheet:true)
        try click(window,518,570,"保存")
        settle()
        try snapshot(window,"updated")
        try verify(book.selected?.address == "架空県編集町" && book.selected?.names.count == 1)
        try click(window,1042,91,"削除確認")
        try verify(book.deleting != nil)

        try snapshot(window,"delete",sheet:true)
        try click(window,70,109,"削除キャンセル")
        settle()
        try verify(book.entries.count == 1 && book.deleting == nil)
        try click(window,1042,91,"削除確認")
        try verify(book.deleting != nil)
        settle()
        try click(window,190,109,"削除確定")
        settle()
        try verify(book.entries.isEmpty)
        print("PASS 追加・編集・削除の確定とキャンセル（ウィンドウ内クリック）")
    }

    static func verify(_ ok:Bool) throws { if !ok { throw BookError("画面の状態が一致しません") } }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        _ = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
            _ = MainActor.assumeIsolated {
                Task { @MainActor in
                    let fixture = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
                    let directory = PostalDirectory(cacheURL: fixture.appendingPathComponent("PostalCodes.zip"))
                    await directory.load()
                    do { try await run(directory); exit(0) } catch { print(error.localizedDescription); exit(1) }
                }
            }
        }
        app.run()
    }
}
