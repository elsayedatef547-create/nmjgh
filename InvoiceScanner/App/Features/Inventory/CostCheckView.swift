import SwiftUI
import SwiftData

/// فحص التكلفة: الأصناف اللي تكلفتها أعلى من سعر بيعها، وأعلى الأصناف قيمة بالتكلفة.
/// بيساعد تلاقي صنف تكلفته غلط (وحدة غلط أو رقم اتبدّل) بيبوّظ قيمة المخزون والربح.
struct CostCheckView: View {
    @Query private var products: [Product]

    private var suspicious: [Product] {
        products
            .filter { $0.cost > 0 && $0.price > 0 && $0.cost > $0.price }
            .sorted { $0.qty * $0.cost > $1.qty * $1.cost }
    }

    private var topByCostValue: [Product] {
        Array(
            products
                .filter { $0.qty > 0 && $0.cost > 0 }
                .sorted { $0.qty * $0.cost > $1.qty * $1.cost }
                .prefix(20)
        )
    }

    var body: some View {
        List {
            Section {
                if suspicious.isEmpty {
                    Text("مفيش صنف تكلفته أعلى من سعر بيعه.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(suspicious.prefix(100)) { product in
                        row(product)
                    }
                }
            } header: {
                Text("تكلفتها أعلى من سعر البيع (\(suspicious.count))")
            } footer: {
                Text("ده غالبًا غلط في التكلفة. صلّح التكلفة من تعديل الصنف أو من الشيت.")
            }

            Section("أعلى 20 صنف قيمة بالتكلفة") {
                ForEach(topByCostValue) { product in
                    row(product)
                }
            }
        }
        .navigationTitle("فحص التكلفة")
    }

    private func row(_ product: Product) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(product.name).font(.subheadline.weight(.semibold))
            HStack(spacing: 10) {
                Text("التكلفة " + Formatters.number(product.cost, minFraction: 2))
                Text("السعر " + Formatters.number(product.price, minFraction: 2))
                Text("الكمية " + Formatters.number(max(product.qty, 0), maxFraction: 3))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text("القيمة بالتكلفة " + Formatters.number(max(product.qty, 0) * product.cost, minFraction: 2))
                .font(.caption.weight(.semibold))
                .foregroundStyle(product.cost > product.price && product.price > 0 ? Color.orange : Color.primary)
        }
        .padding(.vertical, 2)
    }
}
