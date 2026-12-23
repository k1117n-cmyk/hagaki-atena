import SwiftUI
import ApplicationServices

private let paperLabel = "年賀はがき 100×148mm"
private let feeding = "プリンターの案内に従って、はがきの表裏と上下の向きを確認してセットしてください。"

final class JobView: NSView {
    let pages: [Sample]
    init(_ pages: [Sample]) {
        self.pages = pages
        super.init(frame: CGRect(x: 0,y: 0,width: page.width,height: page.height*CGFloat(pages.count)))
    }
    required init?(coder: NSCoder) { nil }
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1,length: pages.count)
        return true
    }
    override func rectForPage(_ number: Int) -> NSRect {
        page.offsetBy(dx: 0,dy: CGFloat(number-1)*page.height)
    }
    override func locationOfPrintRect(_ rect: NSRect) -> NSPoint { .zero }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for (i,sample) in pages.enumerated() {
            let rect = rectForPage(i+1)
            guard rect.intersects(dirtyRect) else { continue }
            context.saveGState()
            context.clip(to: rect)
            context.translateBy(x: 0,y: rect.minY)
            sample.draw(context)
            context.restoreGState()
        }
    }
}

@MainActor
func postcardSettings() throws -> NSPrintInfo {
    let info = NSPrintInfo(dictionary: [:])
    info.paperName = NSPrinter.PaperName(rawValue: "Postcard")
    info.paperSize = page.size
    info.orientation = .portrait
    info.scalingFactor = 1
    info.leftMargin = 0; info.rightMargin = 0; info.topMargin = 0; info.bottomMargin = 0
    info.isHorizontallyCentered = false; info.isVerticallyCentered = false
    info.horizontalPagination = .clip; info.verticalPagination = .clip
    let settings = PMPrintSettings(info.pmPrintSettings())
    guard PMSetDuplex(settings, PMDuplexMode(kPMDuplexNone)) == noErr else {
        throw BookError("片面印刷に設定できません。プリンターの両面設定を確認してください。")
    }
    info.updateFromPMPrintSettings()
    return info
}

@MainActor
func choosePrintInfo(count: Int, printing: Bool) throws -> (NSPrintInfo,String)? {
    let info = try postcardSettings()
    let panel = NSPrintPanel()
    panel.options = [.showsCopies,.showsPaperSize,.showsOrientation,.showsScaling]
    panel.setDefaultButtonTitle(printing ? "印刷条件を確認" : "選択")
    guard panel.runModal(with: info) == NSApplication.ModalResponse.OK.rawValue else { return nil }
    let key = try validateSettings(info,count: count)
    return (info,key)
}

@MainActor
func validateSettings(_ info: NSPrintInfo, count: Int) throws -> String {
    guard info.jobDisposition == .spool, !info.printer.name.isEmpty else {
        throw BookError("プリンターを選択してください。PDFは「PDF保存」から保存できます。")
    }
    var problems = [String]()
    if !(abs(info.paperSize.width-page.width) <= pointsPerMM*0.1 &&
         abs(info.paperSize.height-page.height) <= pointsPerMM*0.1) {
        problems.append("用紙サイズを「はがき（100×148mm）」にしてください。")
    }
    if info.orientation != .portrait { problems.append("用紙の向きを縦にしてください。") }
    if info.horizontalPagination != .clip || info.verticalPagination != .clip {
        problems.append("自動拡大縮小とページ分割をオフにしてください。")
    }
    if info.isHorizontallyCentered || info.isVerticallyCentered {
        problems.append("中央寄せをオフにしてください。")
    }
    if [info.leftMargin,info.rightMargin,info.topMargin,info.bottomMargin].contains(where: { $0 != 0 }) {
        problems.append("余白を0にしてください。")
    }
    let settings = PMPrintSettings(info.pmPrintSettings())
    let format = PMPageFormat(info.pmPageFormat())
    var duplex: PMDuplexMode = 0
    var copies: UInt32 = 0, first: UInt32 = 0, last: UInt32 = 0
    var scale: Double = 0
    if PMGetScale(format,&scale) != noErr {
        problems.append("倍率を確認できません。100%を指定し直してください。")
    } else if !(abs(scale-100) <= 0.01 && abs(info.scalingFactor-1) <= 0.0001) {
        problems.append("倍率を100%にしてください。")
    }
    if PMGetDuplex(settings,&duplex) != noErr {
        problems.append("両面設定を確認できません。「両面」をオフにし直してください。")
    } else if duplex != PMDuplexMode(kPMDuplexNone) {
        problems.append("「両面」をオフにして、片面印刷にしてください。")
    }
    if PMGetCopies(settings,&copies) != noErr {
        problems.append("部数を確認できません。1部を指定し直してください。")
    } else if copies != 1 {
        problems.append("部数を1部にしてください。")
    }
    if PMGetFirstPage(settings,&first) != noErr || PMGetLastPage(settings,&last) != noErr {
        problems.append("ページ範囲を確認できません。「すべて」を選び直してください。")
    } else if first != 1 || ![UInt32(count),UInt32(Int32.max),UInt32.max].contains(last) {
        problems.append("ページ範囲で「すべて」を選択してください。")
    }
    guard problems.isEmpty else { throw BookError(problems.joined(separator:"\n")) }
    let dict = info.dictionary()
    for field in [NSPrintInfo.AttributeKey.pagesAcross,.pagesDown] {
        if let n = dict[field] as? NSNumber, n.intValue != 1 { throw BookError("1面付けを選択してください。") }
    }
    var keys: Unmanaged<CFArray>?
    guard PMPrintSettingsCopyKeys(settings,&keys) == noErr,
          let names = keys?.takeRetainedValue() as? [String] else { throw BookError("印刷条件を取得できません。") }
    var condition = [info.printer.name,info.paperName?.rawValue ?? paperLabel]
    for key in names.sorted() {
        let name = key.lowercased()
        let media = ["media","tray","inputslot","papersource","paperfeed","resolution","quality","papertype"]
        let layout = ["nup","number-up","pagesper","rotation","rotate","scaletofit","fitto","scaling","borderless"]
        guard (media+layout).contains(where: name.contains) else { continue }
        var item: Unmanaged<CFTypeRef>?
        guard PMPrintSettingsGetValue(settings,key as CFString,&item) == noErr, let item else { continue }
        let value = String(describing: item.takeUnretainedValue())
        if layout.contains(where: name.contains) {
            let allowed = ["nup","number-up","pagesper"].contains(where: name.contains) ? ["1"] :
                (name.contains("scaling") ? ["1","1.0","100","100.0"] : ["0","false","none","off"])
            guard allowed.contains(value.lowercased()) else { throw BookError("1面付け・拡大縮小なし・回転なしにしてください（\(key)）。") }
        }
        condition.append(key + "=" + value)
    }
    return condition.joined(separator: "  /  ")
}

@MainActor
extension BookModel {
    func pages(for targets: [Recipient], using adjustment: Adjustment, printable: CGRect? = nil, identifyError: Bool = false) throws -> [Sample] {
        guard !targets.isEmpty, let url = Bundle.main.resourceURL else { throw BookError("印刷対象とフォントを確認してください。") }
        let renderer = try Postcard(resources: url)
        return try targets.map { entry in
            let result: Sample
            do { result = try renderer.render(entry,sender,adjustment) }
            catch {
                if identifyError {
                    outputRecipient = entry
                    outputSender = sender.enabled && (try? renderer.render(entry,Sender(),adjustment)) != nil
                }
                throw error
            }
            if let printable, !page.intersection(printable).contains(result.bounds) {
                if identifyError { outputRecipient = entry }
                throw BookError("\(entry.label) の文字が印字可能範囲に収まりません。印刷位置を確認してください。")
            }
            return result
        }
    }

    func submit(_ targets: [Recipient], run: () -> Bool) throws {
        guard run() else { throw BookError("印刷がキャンセルされたか、送信に失敗しました。") }
        recordSubmittedPrint(targets,at: Date())
    }

    func confirmedOffset(_ response: NSApplication.ModalResponse, saved: Adjustment,
                         alternative: Adjustment?) -> Adjustment? {
        switch response {
        case .alertFirstButtonReturn: return alternative ?? saved
        case .alertSecondButtonReturn where alternative != nil: return saved
        default: return nil
        }
    }

    func exportPages(printing: Bool, proof: DeveloperPage? = nil,
                     choose: @MainActor (Int,Bool) throws -> (NSPrintInfo,String)? = choosePrintInfo,
                     confirm: @MainActor (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() },
                     destination: @MainActor (NSSavePanel) -> URL? = { $0.runModal() == .OK ? $0.url : nil }) {
        let targets = proof == nil ? printTargets : []
        let count = proof == nil ? targets.count : 1
        outputRecipient = nil
        outputSender = false
        do {
            if proof != nil {
                #if DEVELOPER_PRINT
                guard printing, DeveloperPage.isMeasured(profileID) else { throw BookError("用紙が未測定です。") }
                #else
                throw BookError("開発者用ビルドが必要です。")
                #endif
            }
            var info: NSPrintInfo?
            var offset = adjustment
            var alternative: Adjustment?
            if printing {
                guard let (chosen,key) = try choose(count,true) else { return }
                info = chosen.copy() as? NSPrintInfo
                guard info != nil else { throw BookError("印刷設定を複製できません。") }
                offset = try correction(key)
                alternative = try firstPrintChoice(key)
            }
            let alert = NSAlert()
            alert.messageText = proof.map { "開発者試し刷り　" + $0.title + "（1ページ）" }
                ?? "印刷対象\(count)件（非表示\(hiddenCount)件）・\(count)ページ"
            let detail = alternative.map { "プリンター選択前の補正値　" + $0.display } ?? offset.display
            alert.informativeText = [paperLabel,offset.condition,detail,
                printing ? feeding : "印刷時は倍率100%を指定してください。"].joined(separator:"\n")
            if alternative != nil {
                alert.addButton(withTitle:"補正値を使って印刷")
                alert.addButton(withTitle:"両軸0mmで印刷")
            } else {
                alert.addButton(withTitle: printing ? "印刷" : "保存先を選ぶ")
            }
            alert.addButton(withTitle:"キャンセル").keyEquivalent = "\u{1b}"
            guard let selected = confirmedOffset(confirm(alert),saved:offset,alternative:alternative) else { return }
            offset = selected
            let samples: [Sample]
            if let proof, let url = Bundle.main.resourceURL, let info {
                let sample = try proof.render(Postcard(resources:url),offset)
                guard page.intersection(info.imageablePageBounds).contains(sample.bounds) else {
                    throw BookError("試し刷りが印字可能範囲に収まりません。")
                }
                samples = [sample]
            } else {
                samples = try pages(for:targets,using:offset,printable:info?.imageablePageBounds,identifyError:true)
            }
            if let info {
                info.dictionary()[NSPrintInfo.AttributeKey.firstPage] = 1
                info.dictionary()[NSPrintInfo.AttributeKey.lastPage] = samples.count
                let op = NSPrintOperation(view: JobView(samples),printInfo: info)
                op.showsPrintPanel = false
                guard try validateSettings(op.printInfo,count: samples.count) == offset.key,
                      samples.allSatisfy({ op.printInfo.imageablePageBounds.contains($0.bounds) })
                else { throw BookError("印刷条件が変わりました。再度選択してください。") }
                if proof != nil {
                    guard op.run() else { throw BookError("試し刷りをキャンセルしたか、送信に失敗しました。") }
                } else {
                    try submit(targets) { op.run() }
                }
                do { try apply(offset) }
                catch { throw BookError("送信済みです。補正値を保存できませんでした。再印刷は不要です。") }
                if historyError == nil {
                    let done = NSAlert()
                    done.messageText = "\(samples.count)ページを印刷キューへ送信しました。"
                    done.runModal()
                }
            } else {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = "はがき宛名.pdf"
                guard let url = destination(panel) else { return }
                try savePDF(samples,to: url)
            }
        } catch { outputError = error.localizedDescription }
    }
}

final class PositionDraft: ObservableObject {
    @Published var offset = Adjustment()
    @Published var error: String?
}

struct PositionEditor: View {
    @ObservedObject var book: BookModel
    @StateObject private var draft = PositionDraft()
    var body: some View {
        VStack(alignment: .leading,spacing: 16) {
            Text("印刷位置調整").font(.title2.bold())
            Text("用紙プロファイル　" + paperLabel)
            Text(draft.offset.condition).lineLimit(5)
            Button("印刷条件を選ぶ") {
                do {
                    if let (_,key) = try choosePrintInfo(count: book.printTargets.count,printing: false) {
                        draft.offset = try book.correction(key)
                        draft.error = nil
                    }
                } catch { draft.error = error.localizedDescription }
            }
            Text("正の値で右・下へ移動します。各方向 ±5.0 mm")
            Stepper(String(format:"左右補正　%+.1f mm",Double(draft.offset.x)/10),value:$draft.offset.x,in:-50...50)
            Stepper(String(format:"上下補正　%+.1f mm",Double(draft.offset.y)/10),value:$draft.offset.y,in:-50...50)
            if let error = draft.error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("初期値に戻す") { draft.offset.x = 0; draft.offset.y = 0 }
                Spacer()
                Button("キャンセル") { book.adjusting = false }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do { try book.apply(draft.offset); book.adjusting = false }
                    catch { draft.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 475).onAppear { draft.offset = book.adjustment }
    }
}

struct CardPreview: View {
    @ObservedObject var book: BookModel
    let entry: Recipient
    var body: some View {
        VStack {
            HStack {
                Button("前へ") { book.movePreview(-1) }.disabled(book.filtered.first?.id == entry.id)
                Button("次へ") { book.movePreview(1) }.disabled(book.filtered.last?.id == entry.id)
                Spacer()
                Slider(value: $book.zoom,in: 0.5...2,step: 0.1).frame(width: 110)
                Text("\(Int((book.zoom*100).rounded()))%")
            }
            switch Result(catching: { try book.pages(for: [entry],using: book.adjustment)[0] }) {
            case .success(let sample):
                ScrollView(.horizontal) {
                    Canvas { context, size in
                        context.withCGContext { cg in
                            cg.translateBy(x: 0,y: size.height)
                            cg.scaleBy(x: size.width/page.width,y: -size.height/page.height)
                            cg.setFillColor(CGColor(gray:1,alpha:1))
                            cg.fill(page)
                            cg.setStrokeColor(CGColor(red:0.85,green:0.18,blue:0.12,alpha:0.75))
                            cg.setLineWidth(0.7)
                            for frame in frames { cg.stroke(frame.inner) }
                            sample.draw(cg)
                        }
                    }.frame(width: page.width*book.zoom,height: page.height*book.zoom)
                        .border(.secondary)
                        .frame(minWidth: 320)
                }.fixedSize(horizontal: false,vertical: true)
                Text(book.adjustment.display).font(.caption)
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.red)
            }
        }
    }
}
