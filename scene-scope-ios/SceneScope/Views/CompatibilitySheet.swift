import SwiftUI

struct CompatibilitySheet: View {
    let arabicUi: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(CompatibilityMatrix.entries) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(entry.brand) — \(entry.models)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(SceneColors.pureWhite)
                        Spacer()
                        Text(entry.status.label(ar: arabicUi))
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(entry.status == .universal ? SceneColors.signalGreen : SceneColors.sceneOrange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(SceneColors.royalNavyMid)
                            .cornerRadius(6)
                    }
                    Text(entry.transport)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(SceneColors.mutedWhite)
                    Text(arabicUi ? entry.noteAr : entry.noteEn)
                        .font(.system(size: 11))
                        .foregroundColor(SceneColors.mutedWhite.opacity(0.9))
                }
                .listRowBackground(SceneColors.royalNavy)
            }
            .scrollContentBackground(.hidden)
            .background(SceneColors.deepNavy)
            .navigationTitle(arabicUi ? "مصفوفة التوافق • iOS Beta" : "Compatibility • iOS Beta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(arabicUi ? "إغلاق" : "Close") { dismiss() }
                        .foregroundColor(SceneColors.sceneOrange)
                }
            }
        }
        .environment(\.layoutDirection, arabicUi ? .rightToLeft : .leftToRight)
        .preferredColorScheme(.dark)
    }
}
