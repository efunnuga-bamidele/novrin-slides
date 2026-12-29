import NovrinUI

extension Emblem {
    /// A screen on its stand, with a slide on it.
    static let slides = Emblem(light: 0xFFE3A8, middle: 0xD9731F, dark: 0x6B2409, body: square, marks: [
        .init("M52 66h136M120 158v18M92 186l28-22 28 22", stroke: 9, opacity: 0.85),
        .init("M68 76h104v66a8 8 0 0 1-8 8H76a8 8 0 0 1-8-8ZM84 92v10h48V92ZM84 124h12v14H84ZM104 114h12v24h-12ZM124 119h12v19h-12ZM144 106h12v32h-12Z"),
    ])
}
