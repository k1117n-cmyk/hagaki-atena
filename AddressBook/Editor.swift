import SwiftUI

struct Editor: View {
    @ObservedObject var book: BookModel
    @Binding var draft: Draft
    @ObservedObject var postalDirectory: PostalDirectory

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(draft.record.id == 0 ? "宛先を追加" : "宛先を編集").font(.title2.bold())
                Spacer()
                Picker("宛先種別", selection: $draft.record.kind) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).frame(width: 210)
            }.padding(20)
            Divider()
            Form {
                Section("住所") {
                    PostalAddressFields(directory: postalDirectory, postal: $draft.record.postal,
                                        address: $draft.record.address, required: true)
                    TextField("建物名・部屋番号", text: $draft.record.building, axis: .vertical)
                }
                if draft.record.kind == .personal {
                    ForEach(draft.personal.indices, id: \.self) { i in
                        Section {
                            if i > 0 {
                                Toggle("主宛名と同じ姓（印字省略）", isOn: $draft.personal[i].omitted)
                            }
                            if !draft.personal[i].omitted {
                                TextField("姓（必須）", text: $draft.personal[i].surname)
                            }
                            TextField(i == 0 ? "名" : "名（必須）", text: $draft.personal[i].given)
                            titleField($draft.personal[i].title)
                            if i > 0 {
                                Button("この連名を外す", role: .destructive) {
                                    draft.personal.remove(at: i)
                                }
                            }
                        } header: {
                            Text(i == 0 ? "主宛名" : "連名（\(i + 1)人目）")
                        }
                    }
                    if draft.personal.count < 3 {
                        Button { draft.personal.append(Name(omitted: true)) } label: {
                            Label("名前を追加", systemImage: "person.badge.plus")
                        }
                    }
                } else {
                    Section("組織") {
                        TextField("会社・団体名（必須）", text: $draft.record.company)
                        TextField("部署名", text: $draft.record.department)
                        TextField("役職", text: $draft.record.role)
                        TextField("担当者の姓", text: $draft.contact.surname)
                        TextField("担当者の名", text: $draft.contact.given)
                        titleField(Binding(get: {
                            draft.automaticTitle ? draft.defaultTitle : draft.contact.title
                        }, set: {
                            draft.automaticTitle = false
                            draft.contact.title = $0
                        }))
                        Text("名または役職を入力する場合は担当者の姓が必要です。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("備考（印刷されません）") {
                    TextEditor(text: $draft.record.notes).frame(minHeight: 56)
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                if let error = book.editError {
                    Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("キャンセル") { book.cancel() }.keyboardShortcut(.cancelAction)
                Button("保存") { book.save() }.keyboardShortcut(.defaultAction)
            }.padding(18)
        }
        .frame(width: 560, height: 600)
        .interactiveDismissDisabled()
    }

    private func titleField(_ title: Binding<String>) -> some View {
        HStack {
            TextField("敬称", text: title, prompt: Text("なし"))
            Menu("敬称を選択") {
                ForEach(["様", "先生", "御中", ""], id: \.self) { option in
                    Button(option.isEmpty ? "なし" : option) { title.wrappedValue = option }
                }
            }.fixedSize()
        }
    }
}

struct SenderEditor: View {
    @ObservedObject var book: BookModel
    @Binding var draft: Sender
    @ObservedObject var postalDirectory: PostalDirectory

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("差出人設定").font(.title2.bold())
                Spacer()
                Toggle("差出人を印刷する", isOn: $draft.enabled)
            }.padding(20)
            Divider()
            Form {
                Section("全員共通の住所") {
                    PostalAddressFields(directory: postalDirectory, postal: $draft.postal, address: $draft.address)
                    TextField("建物名・部屋番号", text: $draft.building, axis: .vertical)
                }
                Section("差出人（敬称なし）") {
                    Picker("印刷する名前", selection: $draft.nameSelection) {
                        Text(draft.secondGiven.isEmpty ? "登録名（1人）" : "連名（全員）")
                            .tag(SenderNameSelection.all)
                        if !draft.secondGiven.isEmpty || draft.nameSelection == .first {
                            Text("1人目のみ").tag(SenderNameSelection.first)
                        }
                        if !draft.secondGiven.isEmpty || draft.nameSelection == .second {
                            Text("2人目のみ").tag(SenderNameSelection.second)
                        }
                        if !draft.thirdGiven.isEmpty || draft.nameSelection == .third {
                            Text("3人目のみ").tag(SenderNameSelection.third)
                        }
                    }
                    .pickerStyle(.menu)
                    person("1人目", $draft.surname, $draft.given)
                    person("2人目", $draft.secondSurname, $draft.secondGiven)
                    person("3人目", $draft.thirdSurname, $draft.thirdGiven)
                }
                Text("印刷するには郵便番号・住所・1人目の姓が必要です。\n連名の2人目は名だけを印刷します。1人目と同姓なら姓の入力を省略できます。")
                    .foregroundStyle(.secondary)
            }.formStyle(.grouped)
            Divider()
            HStack {
                if let error = book.senderError { Text(error).foregroundStyle(.red) }
                Spacer()
                Button("キャンセル") { book.closeSender() }.keyboardShortcut(.cancelAction)
                Button("保存") { book.saveSender() }.keyboardShortcut(.defaultAction)
            }.padding(20)
        }.frame(width: 560, height: 520)
    }

    private func person(_ label: String, _ surname: Binding<String>, _ given: Binding<String>) -> some View {
        LabeledContent(label) {
            HStack {
                TextField("姓", text: surname).labelsHidden()
                TextField("名", text: given).labelsHidden()
            }.textFieldStyle(.roundedBorder)
        }
    }
}
