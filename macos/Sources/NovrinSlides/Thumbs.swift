import AppKit
import Observation
import SlidesCore
import SwiftUI

/// Small pictures of the slides, drawn beside the window. A new one takes the place of the old one when it is ready.
@MainActor final class Thumbs {
    @MainActor @Observable final class One {
        fileprivate(set) var image: CGImage?
        @ObservationIgnored fileprivate var made: Wanted?
        @ObservationIgnored fileprivate var wanted: Wanted?
        @ObservationIgnored fileprivate var deck = Deck()
        @ObservationIgnored fileprivate var isRunning = false
    }
    struct Wanted: Equatable, Sendable {
        let slide: Slide, theme: Theme, size: CGSize, number: Int, width: Int
    }
    private var all: [ID: One] = [:]
    static let most = 160

    func one(_ id: ID) -> One { if let o = all[id] { return o }; let o = One(); all[id] = o; return o }
    func ask(_ w: Wanted, _ d: Deck) {
        let o = one(w.slide.id)
        o.wanted = w; o.deck = d
        guard !o.isRunning, o.made != w else { return }
        o.isRunning = true
        Task {
            while let next = o.wanted, next != o.made {
                let deck = o.deck, i = try? await Backstage.run { Painter().image(next.slide, deck, number: next.number, width: next.width) }
                o.image = i ?? o.image
                o.made = next
            }
            o.isRunning = false
            o.deck = Deck()
        }
    }
    /// Pictures out of sight go when there are many.
    func outOfSight(_ id: ID) { if all.count > Self.most, let o = all[id], !o.isRunning { all[id] = nil } }
}

/// A slide in the list, in the overview and on the start page.
struct SlidePicture: View {
    let model: DeckModel
    let slide: Slide
    let number: Int
    var width = 400
    var body: some View {
        let one = model.thumbs.one(slide.id), d = model.deck, wanted = Thumbs.Wanted(slide: slide, theme: d.theme, size: d.size, number: number, width: width)
        ZStack {
            Color(cgColor: d.theme.cg(Colour(.paper)))
            if let i = one.image { Image(decorative: i, scale: 1).resizable().interpolation(.high) }
        }
        .aspectRatio(d.width / d.height, contentMode: .fit)
        .onAppear { model.thumbs.ask(wanted, d) }
        .onChange(of: wanted) { model.thumbs.ask(wanted, d) }
        .onDisappear { model.thumbs.outOfSight(slide.id) }
    }
}
