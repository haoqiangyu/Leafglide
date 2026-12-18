import SwiftUI

struct ActivityIndicator: View {
    enum Operation: String, CaseIterable {
        case refresh = "arrow.triangle.2.circlepath"
        case copy = "doc.on.doc"
        case tabs = "rectangle.stack"
        case read = "doc.text"
    }

    let operation: Operation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content(reduceMotion: reduceMotion)
    }

    func content(reduceMotion: Bool) -> some View {
        Group {
            if reduceMotion {
                Image(systemName: operation.rawValue).foregroundStyle(.secondary)
            } else {
                ActivityRing()
            }
        }.frame(width: 16, height: 16)
    }
}

// The AppKit progress indicator creates persistent observation contexts
// each time it is attached to a window. Animate only the visible arc.
private struct ActivityRing: View {
    @State private var turning = false

    var body: some View {
        Circle()
            .stroke(.tint.opacity(0.18), lineWidth: 1.8)
            .overlay {
                Circle()
                    .trim(from: 0, to: 0.68)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .rotationEffect(.degrees(turning ? 360 : 0))
            }
            .frame(width: 13, height: 13)
            .onAppear {
                withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) { turning = true }
            }
            .onDisappear { turning = false }
    }
}
