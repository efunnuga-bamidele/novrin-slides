import NovrinUI
import SlidesCore
import SwiftUI

/// The look of what is picked; with nothing picked, of the slide and the whole presentation.
struct Inspector: View {
    let model: DeckModel
    var body: some View {
        let picked = model.isOverview ? [] : model.editor.picked
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if picked.isEmpty { SlideLooks(model: model) } else { things(picked) }
            }
            .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
        .accessibilityElement(children: .contain).accessibilityLabel("Look")
    }

    @ViewBuilder private func things(_ all: [Item]) -> some View {
        title(all.count > 1 ? "\(all.count) things picked" : all[0].place != nil && all[0].kind == .text ? model.deck.place(all[0], model.slide)?.kind == .title ? "Title" : "Text" : all[0].name)
        if !model.looks.isEmpty { TextLooks(model: model) }
        if all.count == 1, let t = all[0].table { TableLooks(model: model, id: all[0].id, table: t) }
        if all.count == 1, let c = all[0].chart { chart(all[0].id, c) }
        if all.count == 1, all[0].kind == .picture { picture(all[0]) }
        let filled = all.filter { [.text, .shape].contains($0.kind) }, lined = all.filter { [.text, .shape, .picture, .line].contains($0.kind) }
        if !filled.isEmpty {
            row("Filling") { ColourButton(theme: model.deck.theme, now: same(filled.map { $0.fill?.plain }) ?? nil, none: "No filling", name: "Filling") { c in style("Filling", key: "fill") { i in if [.text, .shape].contains(i.kind) { i.fill = c.map(Filling.init) } } } }
        }
        if !lined.isEmpty { border(lined) }
        if all.count == 1, [.shape, .picture].contains(all[0].kind) { form(all[0]) }
        place(all)
        arrange
    }

    // MARK: Pieces

    private func same<T: Equatable>(_ all: [T]) -> T? { all.first.flatMap { f in all.allSatisfy { $0 == f } ? f : nil } }
    private func style(_ title: String, key: String? = nil, _ body: (inout Item) -> Void) { model.edit { $0.style(title, key: key, body) } }

    @ViewBuilder private func border(_ all: [Item]) -> some View {
        let isLine = all.allSatisfy { $0.kind == .line }, now = same(all.map(\.stroke)) ?? nil, title = isLine ? "Line" : "Border"
        VStack(alignment: .leading, spacing: 7) {
            row(title) {
                ColourButton(theme: model.deck.theme, now: same(all.map { $0.stroke?.colour }) ?? nil, none: isLine ? nil : "No border", name: title) { c in
                    style(title, key: "stroke") { i in
                        guard ![.table, .chart].contains(i.kind) else { return }
                        if let c { if i.stroke == nil { i.stroke = Border(c, 2) } else { i.stroke!.colour = c } } else if i.kind != .line { i.stroke = nil }
                    }
                }
            }
            if all.contains(where: { $0.stroke != nil }) {
                Choice(name: "Thickness", all: [("1", 1.0), ("2", 2.0), ("3", 3.0), ("5", 5.0), ("8", 8.0)], now: same(all.map { $0.stroke?.width ?? 0 })) { v in style("Thickness") { $0.stroke?.width = v } }
                Choice(name: "Pattern", all: [("Solid", Pattern.solid), ("Dashed", .dashed), ("Dotted", .dotted)], now: same(all.map { $0.stroke?.pattern ?? .solid })) { v in style("Line Pattern") { $0.stroke?.pattern = v } }
            }
            if isLine {
                let tips: [(String, Tip)] = [("–", .none), ("▶", .arrow), (">", .open), ("●", .dot)]
                Choice(name: "Start", all: tips, now: now?.startTip) { v in style("Line Start") { $0.stroke?.startTip = v } }
                Choice(name: "End", all: tips, now: now?.endTip) { v in style("Line End") { $0.stroke?.endTip = v } }
            }
        }
    }
    private func form(_ i: Item) -> some View {
        row("Shape") {
            Menu { ForEach(Figure.offered, id: \.self) { f in Button(f.title) { style("Shape") { $0.form = f; $0.adjust = []; $0.outline = nil } } } } label: { Text(i.form.title).font(.system(size: 12)).lineLimit(1) }.menuStyle(.button).controlSize(.small).frame(maxWidth: 140)
        }
    }
    private func picture(_ i: Item) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Button("Another Picture…") { Command.choosePictures(model, replacing: i.id) }.buttonStyle(.chip)
            label("For people who cannot see it")
            TextField("What does it show?", text: Binding { i.about } set: { t in style("Description", key: "about") { $0.about = String(t.prefix(1_000)) } }, axis: .vertical).textFieldStyle(.plain).font(.system(size: 12)).lineLimit(1...4).padding(7).background(.white.opacity(0.1), in: .rect(cornerRadius: 7))
        }
    }
    private func chart(_ id: ID, _ c: Chart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Change the Numbers…") { model.sheet = .chart(id) }.buttonStyle(.chip)
            Choice(name: "Kind", all: [("Bars", Chart.Kind.bars), ("Line", .line), ("Pie", .pie)], now: c.kind) { v in model.edit { $0.setChart(id, "Kind of Chart") { $0.kind = v } } }
        }
    }
    @ViewBuilder private func place(_ all: [Item]) -> some View {
        if all.count == 1, all[0].kind != .line {
            let i = all[0]
            VStack(alignment: .leading, spacing: 6) {
                label("Place and size")
                HStack { number("Left", i.x) { v in frame(i) { $0.origin.x = v } }; number("Top", i.y) { v in frame(i) { $0.origin.y = v } } }
                HStack { number("Wide", i.width, 4...20_000) { v in frame(i) { $0.size.width = v } }; number("High", i.height, 4...20_000) { v in frame(i) { $0.size.height = v } } }
                if ![.table, .chart].contains(i.kind) { HStack { number("Turned", i.turn, -360...360) { v in model.edit { $0.turn(i.id, to: v, key: "turn") } }; Spacer() } }
            }
            // A field belongs to one thing: the next one gets fields of its own
            .id(i.id)
        }
    }
    private func frame(_ i: Item, _ body: (inout CGRect) -> Void) { var r = i.frame; body(&r); model.edit { $0.setFrame(i.id, r, title: "Place and Size", key: "frame") } }
    private func number(_ t: String, _ v: Double, _ range: ClosedRange<Double> = -20_000...20_000, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) { Text(t).font(.system(size: 11)).foregroundStyle(Tone.secondary).frame(width: 40, alignment: .leading); NumberField(t, value: Binding { v } set: { set($0) }, in: range, width: 58) }
    }
    private var arrange: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("Put in line")
            HStack(spacing: 5) {
                ForEach([(Command.alignLeft, "align.horizontal.left"), (.alignMiddle, "align.horizontal.center"), (.alignRight, "align.horizontal.right"), (.alignTop, "align.vertical.top"), (.alignCentre, "align.vertical.center"), (.alignBottom, "align.vertical.bottom")], id: \.0) { c, s in button(s, c) }
            }
            HStack(spacing: 5) {
                ForEach([(Command.spreadAcross, "distribute.horizontal.center"), (.spreadDown, "distribute.vertical.center"), (.group, "square.on.square.dashed"), (.ungroup, "square.slash"), (.toFront, "square.3.layers.3d.top.filled"), (.toBack, "square.3.layers.3d.bottom.filled")], id: \.0) { c, s in button(s, c) }
            }
        }
    }
    private func button(_ s: String, _ c: Command) -> some View { Small(symbol: s, name: c.title) { c.run(model) }.disabled(!c.isPossible(model)) }
}

private func title(_ t: String) -> some View { Text(t).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader) }
private func label(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(Tone.secondary) }
private func row(_ t: String, @ViewBuilder _ content: () -> some View) -> some View { HStack { label(t); Spacer(); content() } }

private struct Small: View {
    let symbol, name: String
    var on = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 25).background(.white.opacity(on ? 0.32 : 0.1), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }
            .buttonStyle(.plain).opacity(enabled ? 1 : 0.4).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
private struct Switch: View {
    let name: String
    let isOn: Binding<Bool>
    var body: some View { HStack { Text(name).accessibilityHidden(true); Spacer(); Toggle(name, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini) }.font(.system(size: 12)) }
}
private struct Choice<T: Hashable>: View {
    let name: String
    let all: [(String, T)]
    let now: T?
    let set: (T) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            label(name)
            HStack(spacing: 0) {
                ForEach(all, id: \.1) { t, v in
                    Button { set(v) } label: { Text(t).font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity).frame(height: 24).background(.white.opacity(now == v ? 0.3 : 0), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("\(name): \(t)").accessibilityAddTraits(now == v ? .isSelected : [])
                }
            }
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 7))
        }
    }
}

/// The colours of the theme in several strengths, or any other.
struct ColourButton: View {
    let theme: Theme
    let now: Colour?
    let none: String?
    let name: String
    let set: (Colour?) -> Void
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            RoundedRectangle(cornerRadius: 6).fill(now.map { Color(cgColor: theme.cg($0)) } ?? .clear)
                .overlay { if now == nil { Path { p in p.move(to: CGPoint(x: 4, y: 18)); p.addLine(to: CGPoint(x: 40, y: 4)) }.stroke(.white.opacity(0.5)) } }
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.45)))
                .frame(width: 44, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel("\(name): choose a colour")
        .popover(isPresented: $isOpen, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach([0, 60, 30, -25, -50], id: \.self) { shade in
                    HStack(spacing: 6) {
                        ForEach([Slot.paper, .ink, .paper2, .ink2] + Slot.accents, id: \.self) { s in
                            let c = Colour(s, shade)
                            Button { set(c); isOpen = false } label: { Circle().fill(Color(cgColor: theme.cg(c))).frame(width: 20, height: 20).overlay(Circle().strokeBorder(.white.opacity(0.4))).padding(2).overlay(Circle().strokeBorder(.white, lineWidth: now == c ? 2 : 0)) }
                                .buttonStyle(.plain).accessibilityLabel("\(Self.names[s] ?? s.rawValue)\(shade > 0 ? ", lighter" : shade < 0 ? ", darker" : "")")
                        }
                    }
                }
                HStack {
                    if let none { Button(none) { set(nil); isOpen = false }.buttonStyle(.chip) }
                    ColorPicker("Any other", selection: Binding { now.map { Color(cgColor: theme.cg($0)) } ?? .white } set: { c in
                        guard let k = NSColor(c).usingColorSpace(.sRGB) else { return }
                        set(Colour(RGB(red: k.redComponent, green: k.greenComponent, blue: k.blueComponent), opacity: Int((k.alphaComponent * 100).rounded())))
                    }).font(.system(size: 12))
                }
                Text("The upper colours change with the theme.").font(.system(size: 11)).foregroundStyle(Tone.secondary)
            }
            .padding(14).foregroundStyle(.white).background(Palette.orange.dark).environment(\.colorScheme, .dark)
        }
    }
    static let names: [Slot: String] = [.paper: "Background", .ink: "Text", .paper2: "Second background", .ink2: "Second text", .accent1: "Colour 1", .accent2: "Colour 2", .accent3: "Colour 3", .accent4: "Colour 4", .accent5: "Colour 5", .accent6: "Colour 6"]
}

// MARK: Text

private struct TextLooks: View {
    let model: DeckModel
    private static let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
    private func same<T: Equatable>(_ all: [T]) -> T? { all.first.flatMap { f in all.allSatisfy { $0 == f } ? f : nil } }
    private func toggle(_ c: Command, _ s: String) -> some View { Small(symbol: s, name: c.title, on: c.isOn(model) == true) { c.run(model) } }
    var body: some View {
        let looks = model.looks, t = model.deck.theme, font = same(looks.map(\.font)), items = model.editor.picked.filter(\.takesText)
        VStack(alignment: .leading, spacing: 7) {
            Menu {
                Button("Of the theme, for titles (\(t.headFont))") { set("+head") }
                Button("Of the theme, for text (\(t.bodyFont))") { set("+body") }
                Divider()
                ForEach(Self.families, id: \.self) { f in Button(f) { set(f) } }
            } label: { Text(font.map(t.font) ?? "Several fonts").font(.system(size: 12)).lineLimit(1) }
                .menuStyle(.button).controlSize(.small).accessibilityLabel("Font")
            HStack(spacing: 5) {
                Small(symbol: "minus", name: "Smaller text (⇧⌘-)") { Command.smaller.run(model) }
                NumberField("Text size", value: Binding { same(looks.map(\.size)) ?? looks.first?.size ?? 18 } set: { v in model.format("Text Size", key: "size") { s, _ in s.size = v } }, in: 1...400, width: 52)
                Small(symbol: "plus", name: "Larger text (⇧⌘+)") { Command.larger.run(model) }
                ColourButton(theme: t, now: same(looks.map(\.colour)), none: nil, name: "Text colour") { c in model.format("Text Colour", key: "colour") { s, _ in s.colour = c } }
            }
            HStack(spacing: 5) {
                toggle(.bold, "bold"); toggle(.italic, "italic"); toggle(.underline, "underline")
                Small(symbol: "strikethrough", name: "Struck out", on: same(looks.map(\.strike)) == true) { let on = same(looks.map(\.strike)) != true; model.format("Strike Out") { s, _ in s.strike = on } }
            }
            HStack(spacing: 5) {
                toggle(.left, "text.alignleft"); toggle(.centre, "text.aligncenter"); toggle(.right, "text.alignright")
                if !items.isEmpty {
                    let a = same(items.map(\.box.anchor))
                    ForEach([(Anchor.top, "align.vertical.top", "Text at the top"), (.middle, "align.vertical.center", "Text halfway down"), (.bottom, "align.vertical.bottom", "Text at the bottom")], id: \.0) { v, s, n in Small(symbol: s, name: n, on: a == v) { model.edit { $0.style("Text Height") { if $0.takesText { $0.box.anchor = v } } } } }
                }
            }
            HStack(spacing: 5) {
                toggle(.bullets, "list.bullet"); toggle(.numbered, "list.number")
                Small(symbol: "decrease.indent", name: Command.higher.title) { Command.higher.run(model) }
                Small(symbol: "increase.indent", name: Command.deeper.title) { Command.deeper.run(model) }
            }
            Choice(name: "Space between lines", all: [("Tight", 0.9), ("Normal", 1.0), ("Wide", 1.2), ("Wider", 1.5)], now: same(looks.map(\.spacing))) { v in model.formatParagraphs("Line Spacing") { t, r, _ in t.formatParagraphs(r) { $0.spacing = v } } }
        }
    }
    private func set(_ f: String) { model.format("Font") { s, _ in s.font = f } }
}

// MARK: Tables

private struct TableLooks: View {
    let model: DeckModel
    let id: ID
    let table: SlidesCore.Table
    private var cell: Cell { model.caret?.item == id ? model.caret?.cell ?? Cell(row: table.rows.count - 1, column: table.columns.count - 1) : Cell(row: table.rows.count - 1, column: table.columns.count - 1) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Rows: \(table.rows.count)") { HStack(spacing: 5) { Small(symbol: "minus", name: "Delete the row") { change("Delete Row") { t, c in t.removeRow(c.row) } }.disabled(table.rows.count < 2); Small(symbol: "plus", name: "Add a row below") { change("Add Row") { t, c in t.insertRow(at: c.row + 1) } }.disabled(table.rows.count >= Limits.rows) }.frame(width: 80) }
            row("Columns: \(table.columns.count)") { HStack(spacing: 5) { Small(symbol: "minus", name: "Delete the column") { change("Delete Column") { t, c in t.removeColumn(c.column) } }.disabled(table.columns.count < 2); Small(symbol: "plus", name: "Add a column on the right") { change("Add Column") { t, c in t.insertColumn(at: c.column + 1) } }.disabled(table.columns.count >= Limits.columns) }.frame(width: 80) }
            Text(model.caret?.item == id ? "Means the row and column you are writing in." : "Means the last row and column. Click into a cell to choose another.").font(.system(size: 11)).foregroundStyle(Tone.tertiary).fixedSize(horizontal: false, vertical: true)
            Choice(name: "Look", all: [("Coloured", SlidesCore.Table.Look.coloured), ("Lines", .lines), ("Plain", .none)], now: table.look) { v in model.edit { $0.setTable(id, "Table Look") { $0.look = v } } }
            Switch(name: "First row is a heading", isOn: Binding { table.hasHeader } set: { v in model.edit { $0.setTable(id, "Heading") { $0.hasHeader = v } } })
            Switch(name: "Every second row darker", isOn: Binding { table.hasBands } set: { v in model.edit { $0.setTable(id, "Stripes") { $0.hasBands = v } } })
        }
    }
    private func change(_ title: String, _ body: (inout SlidesCore.Table, Cell) -> Void) {
        let c = cell
        model.canvas.finish()
        model.edit { $0.setTable(id, title) { body(&$0, c) } }
    }
}

// MARK: The slide

private struct SlideLooks: View {
    let model: DeckModel
    var body: some View {
        let e = model.editor, d = e.deck, s = e.slide
        VStack(alignment: .leading, spacing: 9) {
            title(e.pickedSlides.count > 1 ? "\(e.pickedSlides.count) slides" : "This slide")
            row("Layout") {
                Menu { ForEach(d.theme.layouts) { l in Button(l.name) { model.canvas.finish(); model.edit { $0.setLayout(l) } } } } label: { Text(d.layout(s).name).font(.system(size: 12)).lineLimit(1) }.menuStyle(.button).controlSize(.small).frame(maxWidth: 150).accessibilityLabel("Layout")
            }
            row("Background") {
                HStack(spacing: 6) {
                    if s.background != nil { Button("As the theme") { model.edit { $0.setBackground(nil) } }.buttonStyle(.plain).font(.system(size: 11)).underline() }
                    ColourButton(theme: d.theme, now: (s.background ?? d.layout(s).background ?? d.theme.background).plain, none: "As the theme", name: "Background") { c in model.edit { $0.setBackground(c.map(Filling.init), key: "background") } }
                }
            }
            Choice(name: "Comes in", all: [("At once", Transition.none), ("Fade", .fade), ("Push", .push), ("Wipe", .wipe)], now: s.transition) { v in model.edit { $0.setTransition(v) } }
            Button("The same for all slides") { model.edit { $0.setTransition(s.transition, all: true) } }.buttonStyle(.plain).font(.system(size: 11)).underline().foregroundStyle(Tone.secondary)
            Switch(name: "Hide while presenting", isOn: Binding { s.isHidden } set: { v in model.edit { $0.setHidden(v) } })
        }
        VStack(alignment: .leading, spacing: 9) {
            title("The whole presentation")
            Switch(name: "Slide numbers", isOn: Binding { e.hasNumbers } set: { v in model.edit { $0.setNumbers(v) } })
            label("Theme")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible())], spacing: 9) {
                ForEach(Theme.names, id: \.self) { n in
                    let t = Self.themes[n]!, on = d.theme.id == n
                    Button { model.canvas.finish(); if let new = Theme.all(d.size).first(where: { $0.id == n }) { model.edit { $0.use(new) } } } label: {
                        VStack(spacing: 4) {
                            ThemePicture(theme: t).clipShape(.rect(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Palette.orange.bright : .white.opacity(0.2), lineWidth: on ? 2 : 1))
                            Text(t.name).font(.system(size: 11, weight: on ? .semibold : .regular))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Theme \(t.name)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
    private static let themes = Dictionary(uniqueKeysWithValues: Theme.all(CGSize(width: 960, height: 540)).map { ($0.id, $0) })
}
