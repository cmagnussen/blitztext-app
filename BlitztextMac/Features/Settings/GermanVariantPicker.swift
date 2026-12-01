import SwiftUI

/// "Schreibweise": German as in Germany and Austria, or as in Switzerland and Liechtenstein.
/// "Automatisch" shows which of the two applies on this Mac and updates when the region
/// changes in macOS.
struct GermanVariantPicker: View {
    @Binding var selection: GermanVariant
    @State private var systemIsSwiss = GermanVariant.systemIsSwiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Schreibweise")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)

                Picker("", selection: $selection) {
                    ForEach(GermanVariant.allCases) { variant in
                        Text(variant.label(systemIsSwiss: systemIsSwiss)).tag(variant)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }

            Text(GermanVariant.explanation(system: "macOS"))
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
            systemIsSwiss = GermanVariant.systemIsSwiss
        }
    }
}
