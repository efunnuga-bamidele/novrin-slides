import NovrinUI
import SlidesCore
import SwiftUI

private struct Frame<Content: View>: View {
    let title: String
    let width: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(22).frame(width: width)
        .background(Backdrop(.orange))
        .foregroundStyle(.white).environment(\.colorScheme, .dark).tint(Palette.orange.bright)
    }
}
extension DeckModel {
    /// The panels of macOS need our sheet to be gone.
    func after(_ body: @escaping @MainActor () async -> Void) { sheet = nil; Task { while window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(30)) }; await body() } }
}
private struct Which: View {
    @Bindable var model: DeckModel
    var body: some View {
        Picker("Which", selection: $model.exportChoice.onlyThis) { Text("All slides").tag(false); Text("Only slide \(model.editor.index + 1)").tag(true) }
        if !model.exportChoice.onlyThis, model.deck.slides.contains(where: \.isHidden) { Toggle("Hidden slides too", isOn: $model.exportChoice.hidden) }
    }
}
private struct PageKind: View {
    @Bindable var model: DeckModel
    var body: some View { Picker("On each page", selection: $model.exportChoice.page) { ForEach(Export.Page.allCases, id: \.self) { Text($0.title) } } }
}

struct ExportView: View {
    @Bindable var model: DeckModel
    var body: some View {
        let c = model.exportChoice
        Frame(title: "Export", width: 440) {
            Picker("Format", selection: $model.exportChoice.format) { ForEach(DeckModel.ExportChoice.Format.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            Text(c.format == .pdf ? "For sending and printing. Looks the same everywhere." : c.format == .png ? "Each slide as a PNG picture, all of them in a new folder." : "A copy for PowerPoint and other programs. You go on working in this file.").font(.system(size: 12)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true)
            if c.format != .pptx { Which(model: model) }
            if c.format == .pdf { PageKind(model: model) }
            if c.format == .png { Picker("Size", selection: $model.exportChoice.width) { Text("1280 pixels wide").tag(1_280); Text("1920 pixels wide").tag(1_920); Text("3840 pixels wide").tag(3_840) } }
            HStack {
                Spacer()
                Button("Cancel") { model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
                Button("Export…") { let c = model.exportChoice; model.after { await model.export(c) } }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct PrintSheet: View {
    let model: DeckModel
    var body: some View {
        Frame(title: "Print", width: 440) {
            PageKind(model: model)
            Which(model: model)
            HStack {
                Spacer()
                Button("Cancel") { model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
                Button("Print…") { model.after { Printing.start(model) } }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: The numbers of a chart

/// What is written in the sheet, as text, until it is taken over.
struct ChartDraft: Equatable {
    var title: String, labels: [String], names: [String]
    /// Row by row; a row is a label.
    var cells: [[String]]

    init(_ c: Chart, locale: Locale = .current) {
        title = c.title; labels = c.labels; names = c.series.map(\.name)
        cells = c.labels.indices.map { r in c.series.map { s in s.values.indices.contains(r) ? s.values[r].map { Self.text($0, locale) } ?? "" : "" } }
    }
    static func text(_ v: Double, _ l: Locale) -> String { v.formatted(.number.grouping(.never).precision(.significantDigits(1...15)).locale(l)) }
    /// A comma and a point both may stand before the decimals.
    static func number(_ t: String) -> Double? {
        let s = t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }), let v = Double(s), v.isFinite, abs(v) < 1e15 else { return nil }
        return v
    }
    static func isWrong(_ t: String) -> Bool { !t.trimmingCharacters(in: .whitespaces).isEmpty && number(t) == nil }
    var isFine: Bool { !cells.joined().contains(where: Self.isWrong) }
    func put(into c: inout Chart) {
        c.title = title; c.labels = labels
        c.series = names.indices.map { k in Chart.Series(names[k], cells.map { Self.number($0[k]) }) }
    }
    mutating func addRow() { guard labels.count < Limits.values else { return }; labels.append(""); cells.append(names.map { _ in "" }) }
    mutating func addColumn() { guard names.count < Limits.series else { return }; names.append("Series \(names.count + 1)"); for r in cells.indices { cells[r].append("") } }
    mutating func removeRow(_ n: Int) { guard labels.count > 1, labels.indices.contains(n) else { return }; labels.remove(at: n); cells.remove(at: n) }
    mutating func removeColumn(_ n: Int) { guard names.count > 1, names.indices.contains(n) else { return }; names.remove(at: n); for r in cells.indices { cells[r].remove(at: n) } }
}

struct ChartSheet: View {
    let model: DeckModel
    let id: ID
    @State private var draft: ChartDraft?
    var body: some View {
        Frame(title: "The numbers of the chart", width: 620) {
            if let d = draft {
                let isPie = model.editor.item(id)?.chart?.kind == .pie
                field("Title of the chart (may be empty)", Binding { d.title } set: { draft?.title = $0 }).frame(maxWidth: .infinity)
                ScrollView([.horizontal, .vertical]) {
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            Color.clear.frame(width: 130, height: 1)
                            ForEach(d.names.indices, id: \.self) { k in
                                HStack(spacing: 2) { field("Name", bind { $0.names.indices.contains(k) ? $0.names[k] : "" } set: { if $0.names.indices.contains(k) { $0.names[k] = $1 } }, isBold: true); cross("Delete this column", d.names.count > 1) { draft?.removeColumn(k) } }.frame(width: 116)
                            }
                        }
                        ForEach(d.labels.indices, id: \.self) { r in
                            GridRow {
                                HStack(spacing: 2) { cross("Delete this row", d.labels.count > 1) { draft?.removeRow(r) }; field("Label", bind { $0.labels.indices.contains(r) ? $0.labels[r] : "" } set: { if $0.labels.indices.contains(r) { $0.labels[r] = $1 } }) }.frame(width: 130)
                                ForEach(d.names.indices, id: \.self) { k in
                                    field("0", bind { $0.cells.indices.contains(r) && $0.cells[r].indices.contains(k) ? $0.cells[r][k] : "" } set: { if $0.cells.indices.contains(r), $0.cells[r].indices.contains(k) { $0.cells[r][k] = $1 } }, isWrong: ChartDraft.isWrong(d.cells[r][k])).frame(width: 116).multilineTextAlignment(.trailing)
                                }
                            }
                        }
                    }
                    .padding(4)
                }
                .frame(height: min(320, 44 + 36 * CGFloat(d.labels.count)))
                HStack {
                    Button("Add Row") { draft?.addRow() }.buttonStyle(.chip).disabled(d.labels.count >= Limits.values)
                    Button("Add Column") { draft?.addColumn() }.buttonStyle(.chip).disabled(d.names.count >= Limits.series)
                    if isPie, d.names.count > 1 { Text("A pie shows only the first column.").font(.system(size: 12)).foregroundStyle(Tone.warning) }
                    if !d.isFine { Text("What is marked is not a number.").font(.system(size: 12)).foregroundStyle(Tone.warning) }
                }
                HStack {
                    Spacer()
                    Button("Cancel") { model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.cancelAction)
                    Button("Done") { model.edit { $0.setChart(id) { d.put(into: &$0) } }; model.sheet = nil }.buttonStyle(.chip).keyboardShortcut(.defaultAction).disabled(!d.isFine)
                }
            }
        }
        .onAppear { draft = model.editor.item(id)?.chart.map { ChartDraft($0) }; if draft == nil { model.sheet = nil } }
    }
    private func bind(_ get: @escaping (ChartDraft) -> String, set: @escaping (inout ChartDraft, String) -> Void) -> Binding<String> {
        Binding { draft.map(get) ?? "" } set: { t in if var d = draft { set(&d, String(t.prefix(500))); draft = d } }
    }
    private func field(_ t: String, _ b: Binding<String>, isBold: Bool = false, isWrong: Bool = false) -> some View {
        TextField(t, text: b).textFieldStyle(.plain).font(.system(size: 13, weight: isBold ? .semibold : .regular)).padding(.horizontal, 8).frame(height: 28).background(.white.opacity(0.12), in: .rect(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isWrong ? Tone.warning : .clear, lineWidth: 2))
    }
    private func cross(_ t: String, _ can: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(can ? 0.55 : 0.15)) }.buttonStyle(.plain).disabled(!can).help(t).accessibilityLabel(t)
    }
}
