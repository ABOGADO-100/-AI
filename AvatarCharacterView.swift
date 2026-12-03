import SwiftUI

struct AvatarCharacterView: View {
    let state: AvatarState
    @State private var talking = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(.thinMaterial)
                    .frame(width: 108, height: 108)
                    .overlay {
                        Circle()
                            .strokeBorder(.secondary.opacity(0.35), lineWidth: 2)
                    }

                VStack(spacing: 12) {
                    HStack(spacing: 20) {
                        eye
                        eye
                    }

                    mouth
                }
            }
            .scaleEffect(state == .thinking ? 1.03 : 1.0)
            .animation(.easeInOut(duration: 0.45), value: state)

            Text(stateText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 12)
        .task(id: state) {
            talking = false
            guard state == .speaking else { return }

            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.16)) {
                    talking = true
                }
                try? await Task.sleep(for: .milliseconds(160))
                withAnimation(.easeInOut(duration: 0.16)) {
                    talking = false
                }
                try? await Task.sleep(for: .milliseconds(160))
            }
        }
    }

    private var eye: some View {
        Circle()
            .fill(.primary)
            .frame(width: 10, height: 10)
    }

    private var mouth: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(.primary.opacity(0.85))
            .frame(width: 24, height: talking ? 13 : 5)
            .animation(.easeInOut(duration: 0.16), value: talking)
    }

    private var stateText: String {
        switch state {
        case .idle: return "待機中"
        case .listening: return "聞いています"
        case .thinking: return "考えています"
        case .speaking: return "話しています"
        }
    }
}
