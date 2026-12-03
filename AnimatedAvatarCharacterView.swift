import SwiftUI

struct AnimatedAvatarCharacterView: View {
    let state: AvatarState

    @State private var blink = false
    @State private var mouthPhase = 0
    @State private var idlePhase = 0.0

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(.thinMaterial)
                    .overlay(
                        Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 2)
                    )
                    .shadow(radius: 10)

                Circle()
                    .trim(from: 0, to: 0.62)
                    .stroke(
                        .primary.opacity(0.22),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-35))
                    .padding(12)

                HStack(spacing: 34) {
                    eye
                    eye
                }
                .offset(y: -8)

                mouth.offset(y: 24)

                if state == .thinking {
                    ThinkingDots().offset(y: -62)
                }
            }
            .frame(width: 150, height: 150)
            .scaleEffect(state == .idle ? 1.0 : 1.015)
            .offset(y: sin(idlePhase) * 1.5)
            .animation(.easeInOut(duration: 0.25), value: state)

            Text(state.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 12)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                blink.toggle()

                if state == .speaking {
                    mouthPhase = (mouthPhase + 1) % 3
                }

                idlePhase += 0.7
            }
        }
    }

    private var eye: some View {
        Capsule()
            .fill(.primary)
            .frame(width: 9, height: blink ? 2 : 22)
            .animation(.easeInOut(duration: 0.08), value: blink)
    }

    private var mouth: some View {
        Group {
            if state == .speaking {
                Circle()
                    .fill(.primary.opacity(0.85))
                    .frame(
                        width: mouthPhase == 1 ? 22 : 14,
                        height: mouthPhase == 2 ? 18 : 10
                    )
            } else {
                Capsule()
                    .fill(.primary.opacity(0.85))
                    .frame(width: 30, height: 5)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: mouthPhase)
    }
}

private struct ThinkingDots: View {
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(.primary.opacity(0.55))
                    .frame(width: 6, height: 6)
                    .scaleEffect(phase == index ? 1.35 : 0.8)
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(180))
                phase = (phase + 1) % 3
            }
        }
    }
}
