import SwiftUI
import ControlRouterCore

/// Studio patchbay matrix table connecting physical hardware control ports to target audio and video parameters.
public struct ControlMatrixView: View {
    public let bindings: [ControlBinding]
    public let onToggleBinding: (BindingID, Bool) -> Void
    public let onDeleteBinding: (BindingID) -> Void

    public init(
        bindings: [ControlBinding],
        onToggleBinding: @escaping (BindingID, Bool) -> Void,
        onDeleteBinding: @escaping (BindingID) -> Void
    ) {
        self.bindings = bindings
        self.onToggleBinding = onToggleBinding
        self.onDeleteBinding = onDeleteBinding
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("HARDWARE CONTROL ROUTING MATRIX")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                Spacer()
                Text("\(bindings.count) ACTIVE BINDINGS")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.cyan)
            }
            .padding(.horizontal)
            .padding(.top, 8)

            if bindings.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 32))
                        .foregroundColor(.gray.opacity(0.5))
                    Text("No hardware bindings configured")
                        .font(.system(size: 12))
                        .foregroundColor(.gray)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(bindings) { binding in
                            bindingRow(binding)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .background(Color.black.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func bindingRow(_ binding: ControlBinding) -> some View {
        HStack(spacing: 12) {
            // Source Port Badge
            HStack(spacing: 4) {
                Circle()
                    .fill(binding.isEnabled ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(binding.sourcePortId.rawValue)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.white)
            }
            .frame(width: 140, alignment: .leading)

            Image(systemName: "arrow.right")
                .font(.system(size: 10))
                .foregroundColor(.gray)

            // Target Parameter Badge
            Text(binding.target.targetIdentifier.rawValue)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.cyan)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Curve Badge
            Text(curveDescription(binding.profile.curve))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.1))
                .clipShape(Capsule())
                .foregroundColor(.yellow)

            // Enable Toggle Button
            Button(action: {
                onToggleBinding(binding.id, !binding.isEnabled)
            }) {
                Image(systemName: binding.isEnabled ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(binding.isEnabled ? .green : .gray)
            }
            .buttonStyle(.plain)

            // Delete Button
            Button(action: {
                onDeleteBinding(binding.id)
            }) {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundColor(.red.opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func curveDescription(_ curve: CurveType) -> String {
        switch curve {
        case .linear: return "LIN"
        case .audioLogarithmic: return "LOG (dB)"
        case .exponential: return "EXP"
        case .sigmoid: return "SIGMOID"
        case .cubicBezier: return "BEZIER"
        }
    }
}
