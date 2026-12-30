import XCTest
import SwiftData
@testable import InvoiceScanner

/// اختبارات للأجزاء الحساسة: تحويل الأرقام، الضريبة، مطابقة الأسماء، بصمة الفاتورة، وخصم/إرجاع المخزون.
final class CoreLogicTests: XCTestCase {

    // MARK: Numbers

    func testParsedDoubleHandlesCommonFormats() {
        XCTAssertEqual("1,234.50".parsedDouble ?? -1, 1234.5, accuracy: 0.0001)
        XCTAssertEqual("1.234,50".parsedDouble ?? -1, 1234.5, accuracy: 0.0001)
        XCTAssertEqual("21,5".parsedDouble ?? -1, 21.5, accuracy: 0.0001)
        XCTAssertEqual("١٢٣".parsedDouble ?? -1, 123, accuracy: 0.0001)
        XCTAssertNil("abc".parsedDouble)
    }

    // MARK: Tax

    func testIVAIsAppliedOnlyInIVAMode() {
        XCTAssertEqual(TaxMode.tax(100, mode: TaxMode.iva), 21, accuracy: 0.0001)
        XCTAssertEqual(TaxMode.tax(100, mode: TaxMode.none), 0, accuracy: 0.0001)
        XCTAssertEqual(TaxMode.tax(100, mode: TaxMode.exempt), 0, accuracy: 0.0001)
    }

    func testIVAIsRoundedToCents() {
        // 10.03 × 21% = 2.1063 → 2.11
        XCTAssertEqual(TaxMode.tax(10.03, mode: TaxMode.iva), 2.11, accuracy: 0.0001)
    }

    // MARK: Discount

    func testDiscountIsAppliedBeforeTax() {
        // 100 − 10% = 90، + IVA 21% = 108.90
        XCTAssertEqual(InvoiceTotals.finalTotal(base: 100, percent: 10, mode: TaxMode.iva), 108.9, accuracy: 0.0001)
        XCTAssertEqual(InvoiceTotals.finalTotal(base: 100, percent: 10, mode: TaxMode.none), 90, accuracy: 0.0001)
        XCTAssertEqual(InvoiceTotals.finalTotal(base: 100, percent: 0, mode: TaxMode.iva), 121, accuracy: 0.0001)
    }

    func testPercentForTargetTotalWithoutTax() {
        let percent = InvoiceTotals.percent(forFinalTotal: 90, base: 100, mode: TaxMode.none)
        XCTAssertEqual(percent, 10, accuracy: 0.0001)
    }

    func testPercentForTargetTotalWithIVA() {
        // الإجمالي الأصلي 121 (شامل الضريبة). الهدف 108.90 يعني خصم 10%.
        let percent = InvoiceTotals.percent(forFinalTotal: 108.9, base: 100, mode: TaxMode.iva)
        XCTAssertEqual(percent, 10, accuracy: 0.0001)
    }

    func testDiscountNeverRaisesThePriceOrExceeds100() {
        XCTAssertEqual(InvoiceTotals.percent(forFinalTotal: 500, base: 100, mode: TaxMode.none), 0, accuracy: 0.0001)
        XCTAssertEqual(InvoiceTotals.percent(forFinalTotal: -5, base: 100, mode: TaxMode.none), 100, accuracy: 0.0001)
        XCTAssertEqual(InvoiceTotals.percent(forFinalTotal: 50, base: 0, mode: TaxMode.none), 0, accuracy: 0.0001)
    }

    // MARK: Customers

    func testCustomerKeyIgnoresCaseSpacesAndDiacritics() {
        XCTAssertEqual("  أحمد   علي ".customerKey, "أحمد علي".customerKey)
        XCTAssertEqual("Juan  PÉREZ".customerKey, "juan perez".customerKey)
    }

    func testCustomerInvoicesAreFilteredByNameAndMonth() {
        let cal = Calendar.current
        let oct = cal.date(from: DateComponents(year: 2026, month: 10, day: 15))!
        let nov = cal.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        let a = Invoice(title: "A", supplier: " أحمد  علي ", date: oct)
        let b = Invoice(title: "B", supplier: "أحمد علي", date: nov)
        let c = Invoice(title: "C", supplier: "سامي", date: oct)
        let supply = Invoice(title: "D", supplier: "أحمد علي", date: oct)
        supply.kind = InvoiceKind.supply

        let found = CustomerDirectory.invoices(
            of: "أحمد علي".customerKey, in: MonthHelper.start(of: oct), from: [a, b, c, supply], preparedOnly: false
        )
        XCTAssertEqual(found.map(\.title), ["A"])
    }

    // MARK: Shops

    func testCustomerIsNotAShopByDefault() {
        XCTAssertFalse(Customer(name: "سامي").isShop)
        XCTAssertTrue(Customer(name: "محل 1", isShop: true).isShop)
    }

    private func transferItem(_ name: String, code: String, qty: Double, price: Double) -> InvoiceItem {
        let item = InvoiceItem(name: name, code: code, qty: qty, unitPrice: price, total: qty * price)
        item.customPrice = price   // التحويل بيجمّد السعر
        return item
    }

    func testShopReportAggregatesSameProductAcrossInvoices() {
        let a = Invoice(title: "TRF-1", supplier: "محل 1")
        a.items = [transferItem("شامبو", code: "SH01", qty: 2, price: 3), transferItem("صابون", code: "SO01", qty: 1, price: 10)]
        let b = Invoice(title: "TRF-2", supplier: "محل 1")
        b.items = [transferItem("شامبو", code: "sh01", qty: 3, price: 3)]

        let lines = ShopReport.lines(for: [a, b], matcher: StockMatcher(products: []))
        XCTAssertEqual(lines.count, 2)
        // الأعلى قيمة أولًا: صابون 10، شامبو 15 → شامبو الأول
        XCTAssertEqual(lines[0].name, "شامبو")
        XCTAssertEqual(lines[0].qty, 5, accuracy: 0.0001)
        XCTAssertEqual(lines[0].value, 15, accuracy: 0.0001)
        XCTAssertEqual(lines[1].value, 10, accuracy: 0.0001)
    }

    func testShopReportUsesFrozenTransferPrice() {
        let inv = Invoice(title: "TRF-1", supplier: "محل 1")
        inv.items = [transferItem("شامبو", code: "SH01", qty: 4, price: 2.5)]
        let lines = ShopReport.lines(for: [inv], matcher: StockMatcher(products: []))
        XCTAssertEqual(lines.first?.value ?? 0, 10, accuracy: 0.0001)
    }

    func testShopReportCSVHasTotalsAndEscapesQuotes() {
        let inv = Invoice(title: "TRF-1", supplier: "محل 1")
        inv.items = [transferItem("شامبو \"كبير\"", code: "SH01", qty: 2, price: 5)]
        let csv = ShopReport.csv(shop: "محل 1", monthStart: MonthHelper.start(of: Date()), invoices: [inv], matcher: StockMatcher(products: []))
        XCTAssertTrue(csv.contains("\"شامبو \"\"كبير\"\"\""))
        XCTAssertTrue(csv.contains("10.00"))
    }

    func testShopProfitSeparatesShopAndOwnerView() {
        let profit = ShopProfit(sales: 1000, transfers: 600, ownerCost: 450, expenses: 250)
        XCTAssertEqual(profit.shopProfit, 150, accuracy: 0.0001)
        XCTAssertEqual(profit.ownerProfit, 300, accuracy: 0.0001)
    }

    func testShopProfitCanBeNegative() {
        let profit = ShopProfit(sales: 100, transfers: 300, ownerCost: 200, expenses: 50)
        XCTAssertEqual(profit.shopProfit, -250, accuracy: 0.0001)
    }

    func testOwnerCostFallsBackToTransferPriceAndCountsMissing() {
        let product = Product(name: "شامبو", code: "SH01", qty: 10, price: 5)
        product.sku = "SH01"
        product.cost = 3
        let known = InvoiceItem(name: "شامبو", code: "SH01", qty: 2, unitPrice: 5, total: 10)
        known.customPrice = 5
        let unknown = InvoiceItem(name: "حاجة تانية", code: "ZZ99", qty: 1, unitPrice: 8, total: 8)
        unknown.customPrice = 8
        let inv = Invoice(title: "TRF-1", supplier: "محل 1")
        inv.items = [known, unknown]

        let result = ShopReport.ownerCost(for: [inv], matcher: StockMatcher(products: [product]))
        XCTAssertEqual(result.cost, 2 * 3 + 8, accuracy: 0.0001)
        XCTAssertEqual(result.missing, 1)
    }

    // MARK: Demo mode

    @MainActor
    func testDemoContainerHasFakeDataIncludingShops() throws {
        let schema = Schema([Invoice.self, InvoiceItem.self, Product.self, ArchivedInvoice.self, ProductAlias.self, StockMovement.self, Customer.self, ShopMonth.self, ShopExpense.self])
        let container = DemoData.makeContainer(schema: schema)
        let context = ModelContext(container)
        let products = try context.fetch(FetchDescriptor<Product>())
        let customers = try context.fetch(FetchDescriptor<Customer>())
        let invoices = try context.fetch(FetchDescriptor<Invoice>())
        XCTAssertGreaterThan(products.count, 10)
        XCTAssertEqual(customers.filter(\.isShop).count, 2)
        XCTAssertFalse(invoices.isEmpty)
        // كل الأصناف في الفواتير ليها مطابقة في المخزون الوهمي
        let matcher = StockMatcher(products: products)
        for item in invoices.flatMap(\.items) {
            XCTAssertNotNil(matcher.info(for: item).product, item.name)
        }
    }

    // MARK: Stock value

    func testStockValueAtCostAndPrice() {
        let a = Product(name: "A", code: "1", qty: 10, price: 5); a.cost = 3
        let b = Product(name: "B", code: "2", qty: 2, price: 20); b.cost = 12
        let value = StockValue(products: [a, b])
        XCTAssertEqual(value.atCost, 10 * 3 + 2 * 12, accuracy: 0.0001)
        XCTAssertEqual(value.atPrice, 10 * 5 + 2 * 20, accuracy: 0.0001)
        XCTAssertEqual(value.expectedProfit, 90 - 54, accuracy: 0.0001)
        XCTAssertEqual(value.missingCost, 0)
    }

    func testStockValueIgnoresNegativeAndFlagsMissingCostWithoutInflatingProfit() {
        let a = Product(name: "A", code: "1", qty: 10, price: 5); a.cost = 3
        let noCost = Product(name: "B", code: "2", qty: 4, price: 100)
        let negative = Product(name: "C", code: "3", qty: -5, price: 50); negative.cost = 10
        let value = StockValue(products: [a, noCost, negative])
        XCTAssertEqual(value.atCost, 30, accuracy: 0.0001)
        XCTAssertEqual(value.atPrice, 50 + 400, accuracy: 0.0001)
        XCTAssertEqual(value.missingCost, 1)
        // الربح المتوقع من الصنف اللي ليه تكلفة بس: 50 − 30
        XCTAssertEqual(value.expectedProfit, 20, accuracy: 0.0001)
    }

    // MARK: Name matching

    func testSameProductIgnoresWordOrderAndPunctuation() {
        let a = NameTokens.core("Dior Sauvage, Eau de Parfum 100ml")
        let b = NameTokens.core("100ml Sauvage Dior")
        XCTAssertTrue(NameTokens.sameProduct(a, b))
    }

    func testDifferentSizeIsNotTheSameProduct() {
        let a = NameTokens.core("Dior Sauvage 50ml")
        let b = NameTokens.core("Dior Sauvage 100ml")
        XCTAssertFalse(NameTokens.sameProduct(a, b))
    }

    // MARK: Fingerprint

    func testFingerprintIsStableAndChangesWithContent() {
        let invoice = Invoice(title: "INV-1", supplier: "S", date: Date(timeIntervalSince1970: 1_700_000_000))
        let item = InvoiceItem(name: "A", code: "111", qty: 2, unitPrice: 5, total: 10, sortIndex: 0)
        invoice.items.append(item)

        let first = InvoiceSyncService.fingerprint(of: invoice)
        XCTAssertEqual(first, InvoiceSyncService.fingerprint(of: invoice))

        item.qty = 3
        XCTAssertNotEqual(first, InvoiceSyncService.fingerprint(of: invoice))
    }

    // MARK: Stock deduction

    func testDeductAndRestoreMoveStockBackAndForth() {
        let product = Product(name: "Widget", code: "123", qty: 5)
        let item = InvoiceItem(name: "Widget", code: "123", qty: 3)

        InventoryService.deduct(item, products: [product])
        XCTAssertEqual(product.qty, 2, accuracy: 0.0001)
        XCTAssertEqual(item.stockDeducted, 3, accuracy: 0.0001)

        InventoryService.restore(item, products: [product])
        XCTAssertEqual(product.qty, 5, accuracy: 0.0001)
        XCTAssertEqual(item.stockDeducted, 0, accuracy: 0.0001)
    }

    func testDeductNeverGoesBelowZeroAndIsNotAppliedTwice() {
        let product = Product(name: "Widget", code: "123", qty: 2)
        let item = InvoiceItem(name: "Widget", code: "123", qty: 5)

        InventoryService.deduct(item, products: [product])
        XCTAssertEqual(product.qty, 0, accuracy: 0.0001)
        XCTAssertEqual(item.stockDeducted, 2, accuracy: 0.0001)

        InventoryService.deduct(item, products: [product])   // تاني مرة: مفيش خصم زيادة
        XCTAssertEqual(product.qty, 0, accuracy: 0.0001)
        XCTAssertEqual(item.stockDeducted, 2, accuracy: 0.0001)
    }

    // MARK: Stock state

    func testStockStates() {
        let product = Product(name: "Widget", code: "123", qty: 2)
        let matcher = StockMatcher(products: [product])

        XCTAssertEqual(matcher.info(for: InvoiceItem(name: "Widget", code: "123", qty: 1)).state, .available)
        XCTAssertEqual(matcher.info(for: InvoiceItem(name: "Widget", code: "123", qty: 5)).state, .partial)
        XCTAssertEqual(matcher.info(for: InvoiceItem(name: "Other", code: "999", qty: 1)).state, .notFound)

        product.qty = 0
        let outMatcher = StockMatcher(products: [product])
        XCTAssertEqual(outMatcher.info(for: InvoiceItem(name: "Widget", code: "123", qty: 1)).state, .out)
    }

    // MARK: Gemini parsing

    func testParseInvoiceAcceptsFencedJSONAndFillsMissingValues() throws {
        let text = """
        ```json
        {"supplier": "ACME", "invoice_number": 123, "date": "05/03/2026", "items": [
          {"name": "Widget", "code": "٠١٢٣", "qty": "2", "unit_price": 5, "total": null},
          {"name": "", "code": null, "qty": null, "unit_price": null, "total": null}
        ]}
        ```
        """
        let result = try GeminiService.parseInvoice(from: text)
        XCTAssertEqual(result.supplier, "ACME")
        XCTAssertEqual(result.invoiceNumber, "123")
        XCTAssertEqual(result.items.count, 1)               // السطر الفاضي اتشال
        XCTAssertEqual(result.items[0].code, "0123")        // الأرقام العربي اتحوّلت
        XCTAssertEqual(result.items[0].qty, 2, accuracy: 0.0001)
        XCTAssertEqual(result.items[0].total, 10, accuracy: 0.0001)   // الإجمالي اتحسب من الكمية × السعر

        let date = try XCTUnwrap(result.date)
        let parts = Calendar.current.dateComponents([.day, .month, .year], from: date)
        XCTAssertEqual(parts.day, 5)                        // الإسباني: يوم/شهر/سنة
        XCTAssertEqual(parts.month, 3)
        XCTAssertEqual(parts.year, 2026)
    }

    func testParseInvoiceThrowsOnGarbage() {
        XCTAssertThrowsError(try GeminiService.parseInvoice(from: "no json here"))
    }

    // MARK: Formatters (cached)

    func testNumberFormatterIsStableAcrossCalls() {
        XCTAssertEqual(Formatters.number(1234.5, minFraction: 2), "1,234.50")
        XCTAssertEqual(Formatters.number(1234.5, minFraction: 2), "1,234.50")
        XCTAssertEqual(Formatters.number(3, maxFraction: 3), "3")
        XCTAssertEqual(Formatters.number(1234.5, minFraction: 2, grouping: false), "1234.50")
    }

    // MARK: Backup compatibility

    func testOldBackupItemsWithoutNewFieldsStillDecode() throws {
        let json = #"{"name":"A","code":"1","qty":1,"unitPrice":2,"total":2,"sortIndex":0,"prepared":true}"#
        let item = try JSONDecoder().decode(BackupItem.self, from: Data(json.utf8))
        XCTAssertNil(item.customPrice)
        XCTAssertNil(item.stockDeducted)
        XCTAssertNil(item.matchedKey)
        XCTAssertTrue(item.prepared)
    }

    // MARK: Automatic SKU

    func testSKUPrefixFollowsSheetStyle() {
        XCTAssertEqual(SKUGenerator.prefix(for: "Al Haramain Amber Oud Gold 100ml"), "HAR")
        XCTAssertEqual(SKUGenerator.prefix(for: "Addicted Silver"), "ADD")
        XCTAssertEqual(SKUGenerator.prefix(for: "عطر عربي"), "PRD")
        XCTAssertEqual(SKUGenerator.prefix(for: "Ab"), "ABX")
    }

    func testSKUNextSkipsExistingOnes() {
        let existing = ["HAR01", "har02", "XYZ01"]
        XCTAssertEqual(SKUGenerator.next(forName: "Al Haramain Oud", existing: existing), "HAR03")
        XCTAssertEqual(SKUGenerator.next(forName: "Addicted", existing: existing), "ADD01")
    }

    // MARK: Sheet deletes

    func testTombstoneMatchesRowBySKUOrBarcode() {
        let bySKU = [ProductTombstone(sku: "HAR01", barcode: "111")]
        let rowSKU = SheetRow(barcode: "999", sku: "har01", name: "", price: 0, cost: 0, qty: 1, image: "")
        let rowOther = SheetRow(barcode: "111", sku: "HAR02", name: "", price: 0, cost: 0, qty: 1, image: "")
        XCTAssertTrue(SheetSyncService.isTombstoned(rowSKU, in: bySKU))
        XCTAssertFalse(SheetSyncService.isTombstoned(rowOther, in: bySKU))   // نفس الباركود بس SKU مختلف = منتج تاني

        let byBarcode = [ProductTombstone(sku: "", barcode: "111")]
        let rowNoSKU = SheetRow(barcode: "111", sku: "", name: "", price: 0, cost: 0, qty: 1, image: "")
        XCTAssertTrue(SheetSyncService.isTombstoned(rowNoSKU, in: byBarcode))
        XCTAssertFalse(SheetSyncService.isTombstoned(rowOther, in: byBarcode))
    }
}

