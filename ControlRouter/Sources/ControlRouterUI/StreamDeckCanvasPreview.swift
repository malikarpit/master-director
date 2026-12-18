import SwiftUI
import ControlRouterCore

/// Visual simulator rendering Stream Deck + physical hardware keys, rotary knobs, and LCD touchstrip.
public struct StreamDeckCanvasPreview: View {
    public var keyStates: [Int: Bool]
    public var dialPositions: [Int: Float]
    public var onKeyPress: (Int, Bool) -> Void
    public var onDialRotate: (Int, Int) -> Void

    public init(
        keyStates: [Int: Bool] = [:],
        dialPositions: [Int: Float] = [:],
        onKeyPress: @escaping (Int, Bool) -> Void,
        onDialRotate: @escaping (Int, Int) -> Void
    ) {
        self.keyStates = keyStates
        self.dialPositions = dialPositions
        self.onKeyPress = onKeyPress
        self.onDialRotate = onDialRotate
    }

    public var body: some View {
        VStack(spacing: 14) {
            Text("ELGATO STREAM DECK + SIMULATOR")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))

            // 8 LCD Key Buttons (2 rows x 4 cols)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 10), count: 4), spacing: 10) {
                ForEach(1...8, id: \.self) { keyIndex in
                    let isDown = keyStates[keyIndex] ?? false
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(isDown ? Color.cyan.opacity(0.4) : Color.black.opacity(0.7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(isDown ? Color.cyan : Color.white.opacity(0.2), lineWidth: 1.5)
                            )
                        Text("KEY \(keyIndex)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(isDown ? .white : .gray)
                    }
                    .frame(width: 56, height: 56)
                    .onTapGesture {
                        onKeyPress(keyIndex, true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            onKeyPress(keyIndex, false)
                        }
                    }
                }
            }

            // Continuous LCD Touchstrip (Simulated)
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.black.opacity(0.9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.white.opacity(0.15), lineWidth: 1)
                    )
                HStack(spacing: 0) {
                    ForEach(1...4, id: \.self) { stripSegment in
                        let level = dialPositions[stripSegment] ?? 0.5
                        VStack(spacing: 2) {
                            Text("ENC \(stripSegment)")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundColor(.gray)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(Color.white.opacity(0.08))
                                    Rectangle()
                                        .fill(LinearGradient(colors: [.cyan, .green], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: geo.size.width * CGFloat(level))
                                }
                            }
                            .frame(height: 6)
                            .clipShape(Capsule())
                        }
                        .padding(.horizontal, 6)
                    }
                }
            }
            .frame(width: 254, height: 36)

            // 4 Rotary Encoders
            HStack(spacing: 22) {
                ForEach(1...4, id: \.self) { dialIndex in
                    let angle = Double(dialPositions[dialIndex] ?? 0.5) * 270.0 - 135.0
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(Color(white: 0.15))
                                .frame(width: 38, height: 38)
                                .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1.5))
                            // Indicator line
                            Rectangle()
                                .fill(Color.cyan)
                                .frame(width: 2, height: 12)
                                .offset(y: -10)
                                .rotationEffect(.degrees(angle))
                        }
                        HStack(spacing: 6) {
                            Button(action: { onDialRotate(dialIndex, -1) }) {
                                Image(systemName: "minus.circle").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            Button(action: { onDialRotate(dialIndex, 1) }) {
                                Image(systemName: "plus.circle").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundColor(.gray)
                    }
                }
            }
        }
        .padding(16)
        .background(Color.black.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
