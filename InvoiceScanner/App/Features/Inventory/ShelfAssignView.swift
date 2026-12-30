import SwiftUI
import UIKit
import SwiftData

/// وضع تحديد الرف: تكتب مكان الرف مرة، وتمسح باركود كل صنف عليه، وكل صنف ياخد المكان ده.
struct ShelfAssignView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var products: [Product]

    private struct Entry: Identifiable {
        let id = UUID()
        let productID: PersistentIdentifier
        let name: String
        let shelf: String
        let previousShelf: String
    }

    @State private var shelf = ""
    @State private var torchOn = false
    @State private var cameraError: String?
    @State private var lastCode = ""
    @State private var lastScanAt = Date.distantPast
    @State private var message = "اكتب مكان الرف ثم امسح باركود الأصناف."
    @State private var messageIsError = false
    @State private var entries: [Entry] = []

    private var trimmedShelf: String { shelf.trimmed.uppercased() }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let cameraError {
                Text(cameraError)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding()
            } else {
                BarcodeScannerRepresentable(
                    isRunning: true,
                    torchOn: torchOn,
                    onScan: { handle($0) },
                    onError: { cameraError = $0 }
                )
                .ignoresSafeArea()

                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 3, dash: [14, 8]))
                    .frame(width: 290, height: 150)
            }

            VStack(spacing: 10) {
                topBar
                Spacer()
                bottomPanel
            }
            .padding()
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.4), in: Circle())
                }
                Spacer()
                Button { torchOn.toggle() } label: {
                    Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.4), in: Circle())
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up")
                    .foregroundStyle(.teal)
                TextField("مكان الرف، مثلًا L5-2", text: $shelf)
                    .font(.title3.monospaced().weight(.semibold))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var bottomPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(messageIsError ? Color.orange : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !entries.isEmpty {
                HStack {
                    Text("اتحدّد في الجلسة دي: \(entries.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("تراجع عن آخر صنف") { undoLast() }
                        .font(.caption.weight(.semibold))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(entries.reversed().prefix(20)) { entry in
                            HStack {
                                Text(entry.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Text(entry.shelf)
                                    .font(.caption.monospaced().weight(.bold))
                                    .foregroundStyle(.teal)
                            }
                        }
                    }
                }
                .frame(maxHeight: 120)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func handle(_ code: String) {
        let now = Date()
        // نفس الباركود ميتحسبش مرتين ورا بعض
        if code == lastCode, now.timeIntervalSince(lastScanAt) < 2.5 { return }
        lastCode = code
        lastScanAt = now

        guard !trimmedShelf.isEmpty else {
            message = "اكتب مكان الرف الأول."
            messageIsError = true
            return
        }

        let key = code.codeKey
        let matched = key.isEmpty ? [] : products.filter {
            $0.code.codeKey == key || (!$0.sku.isEmpty && $0.sku.codeKey == key)
        }
        guard !matched.isEmpty else {
            message = "الباركود \(code) مش موجود في المخزون."
            messageIsError = true
            return
        }

        for product in matched {
            entries.append(Entry(
                productID: product.persistentModelID,
                name: product.name,
                shelf: trimmedShelf,
                previousShelf: product.shelf
            ))
            product.shelf = trimmedShelf
            product.updatedAt = Date()   // عشان يترفع للشيت
        }
        try? modelContext.save()
        AutoSync.request(modelContext)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        message = "\(matched.map { $0.name }.joined(separator: "، ")) ← \(trimmedShelf)"
        messageIsError = false
    }

    private func undoLast() {
        guard let last = entries.popLast() else { return }
        if let product = products.first(where: { $0.persistentModelID == last.productID }) {
            product.shelf = last.previousShelf
            product.updatedAt = Date()
            try? modelContext.save()
            AutoSync.request(modelContext)
        }
        message = "اتلغى مكان: \(last.name)"
        messageIsError = false
    }
}
