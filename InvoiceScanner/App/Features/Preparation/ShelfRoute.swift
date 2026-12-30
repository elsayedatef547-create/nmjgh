import SwiftUI

// MARK: - مناطق المخزن

/// مكان المنطقة على خريطة المخزن (حسب الصورة: حيطين على الجنب، حيط خلفي، ورفّين في النص)
enum ShelfPlace: String, Codable, CaseIterable, Identifiable {
    case leftWall, rightWall, backWall, islandLeft, islandRight, unmapped

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftWall: return "حيط الشمال"
        case .rightWall: return "حيط اليمين"
        case .backWall: return "الحيط الخلفي"
        case .islandLeft: return "الرف الأوسط الأول"
        case .islandRight: return "الرف الأوسط التاني"
        case .unmapped: return "بدون خريطة"
        }
    }
}

/// منطقة في المخزن (اسمها بتكتبه في مكان الصنف: L5-2)
struct ShelfZone: Codable, Identifiable, Equatable {
    var name: String
    /// الفتحة رقم 1 عند الطرف البعيد (مش عند الباب / مش أقصى الشمال)
    var reversed: Bool = false
    var place: ShelfPlace = .unmapped
    var bays: Int = 8
    var uid: String = UUID().uuidString

    var id: String { uid }
}

// MARK: - مسار المشي

struct RoutePlan {
    var order: [Int] = []          // ترتيب الأصناف (فهارسها في القايمة اللي اتبعتت)
    var stopCells: [Int] = []      // وقفات المسار على الشبكة
    var stopLabels: [String] = []  // أسماء الوقفات (L-5 مثلًا)
    var pathCells: [Int] = []      // المسار كامل (للرسم)
    var steps: Int = 0
}

enum ShelfRoute {
    static let storageKey = "shelfRouteZonesV2"

    /// الافتراضي من عدد الفتحات اللي اتحسبت للمخزن: L 8، R 8، B 4، C1 7، C2 7.
    /// الترقيم المفترض: الفتحة 1 الأقرب للباب (وفي الحيط الخلفي أقصى الشمال).
    static let defaultZones: [ShelfZone] = [
        ShelfZone(name: "L", place: .leftWall, bays: 8),
        ShelfZone(name: "C1", place: .islandLeft, bays: 7),
        ShelfZone(name: "C2", place: .islandRight, bays: 7),
        ShelfZone(name: "B", place: .backWall, bays: 4),
        ShelfZone(name: "R", place: .rightWall, bays: 8)
    ]

    static func load() -> [ShelfZone] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let zones = try? JSONDecoder().decode([ShelfZone].self, from: data),
              !zones.isEmpty else { return defaultZones }
        return zones
    }

    static func save(_ zones: [ShelfZone]) {
        if let data = try? JSONEncoder().encode(zones) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    struct Parsed {
        let zoneIndex: Int
        let bay: Int
        let level: Int
    }

    /// مكان الصنف = المنطقة + رقم الفتحة + الدور. أمثلة: L5-2 ، C1-3-1 ، B2-3
    static func parse(_ shelf: String, zones: [ShelfZone]) -> Parsed? {
        let text = shelf.trimmed.uppercased()
        guard !text.isEmpty else { return nil }
        var best: (index: Int, length: Int)? = nil
        for (index, zone) in zones.enumerated() {
            let name = zone.name.trimmed.uppercased()
            if name.isEmpty || !text.hasPrefix(name) { continue }
            if best == nil || name.count > best!.length { best = (index, name.count) }
        }
        guard let match = best else { return nil }
        let rest = String(text.dropFirst(match.length))
        let numbers = rest.split(whereSeparator: { !$0.isASCII || !$0.isNumber }).compactMap { Int($0) }
        let bay = numbers.first ?? 0
        let level = numbers.count > 1 ? numbers[1] : 0
        return Parsed(zoneIndex: match.index, bay: bay, level: level)
    }

    /// ترتيب الأصناف بمسار المشي من الباب (أقصر طريق بين الأرفف على الخريطة).
    static func routeOrder(_ shelves: [String]) -> [Int] {
        plan(shelves, withPath: false).order
    }

    static func plan(_ shelves: [String], withPath: Bool) -> RoutePlan {
        let zones = load()
        let layout = WarehouseLayout(zones: zones)

        struct Stop {
            var label: String
            var cells: [Int]
            var members: [(index: Int, level: Int)]
        }

        var stops: [Stop] = []
        var stopIndex: [String: Int] = [:]
        var rest: [Int] = []

        for (i, shelf) in shelves.enumerated() {
            guard let parsed = parse(shelf, zones: zones) else { rest.append(i); continue }
            let zone = zones[parsed.zoneIndex]
            let cells = layout.accessCells(for: zone, bay: parsed.bay)
            if cells.isEmpty { rest.append(i); continue }
            let key = zone.id + "#" + String(parsed.bay)
            if let s = stopIndex[key] {
                stops[s].members.append((i, parsed.level))
            } else {
                let suffix = parsed.bay > 0 ? "-" + String(parsed.bay) : ""
                stopIndex[key] = stops.count
                stops.append(Stop(label: zone.name.trimmed.uppercased() + suffix, cells: cells, members: [(i, parsed.level)]))
            }
        }

        var result = RoutePlan()
        var orderedStops: [Int] = []

        if !stops.isEmpty, let door = layout.doorCell {
            var cache: [Int: [Int]] = [:]
            func distances(_ from: Int) -> [Int] {
                if let cached = cache[from] { return cached }
                let value = layout.bfs(from: from).dist
                cache[from] = value
                return value
            }

            let nodes: [[Int]] = [[door]] + stops.map { $0.cells }
            let n = nodes.count
            let unreachable = 100_000
            var d = [[Int]](repeating: [Int](repeating: 0, count: n), count: n)
            for i in 0..<n {
                for j in (i + 1)..<n {
                    var best = unreachable
                    for a in nodes[i] {
                        let da = distances(a)
                        for b in nodes[j] {
                            let v = da[b]
                            if v >= 0 && v < best { best = v }
                        }
                    }
                    d[i][j] = best
                    d[j][i] = best
                }
            }
            orderedStops = tour(d).map { $0 - 1 }
        } else {
            rest = Array(shelves.indices)
        }

        var order: [Int] = []
        for s in orderedStops {
            let members = stops[s].members.sorted { a, b in
                if a.level != b.level { return a.level < b.level }
                return a.index < b.index
            }
            order.append(contentsOf: members.map { $0.index })
        }
        let restSorted = rest.sorted { a, b in
            let sa = shelves[a].trimmed
            let sb = shelves[b].trimmed
            if sa.isEmpty != sb.isEmpty { return !sa.isEmpty }
            let c = sa.compare(sb, options: [.numeric, .caseInsensitive])
            if c != .orderedSame { return c == .orderedAscending }
            return a < b
        }
        order.append(contentsOf: restSorted)
        result.order = order

        if withPath, let door = layout.doorCell, !orderedStops.isEmpty {
            var current = door
            for s in orderedStops {
                let search = layout.bfs(from: current)
                let reachable = stops[s].cells.filter { search.dist[$0] >= 0 }
                guard let target = reachable.min(by: { search.dist[$0] < search.dist[$1] }) else { continue }
                result.pathCells.append(contentsOf: layout.reconstruct(parent: search.parent, from: current, to: target))
                result.stopCells.append(target)
                result.stopLabels.append(stops[s].label)
                result.steps += search.dist[target]
                current = target
            }
            let back = layout.bfs(from: current)
            if back.dist[door] >= 0 {
                result.pathCells.append(contentsOf: layout.reconstruct(parent: back.parent, from: current, to: door))
                result.steps += back.dist[door]
            }
        }
        return result
    }

    /// أقصر دورة تقريبية (أقرب جار + 2-opt) تبدأ وتنتهي عند الباب (العقدة 0). بترجّع العقد 1...n-1 بالترتيب.
    private static func tour(_ d: [[Int]]) -> [Int] {
        let n = d.count
        if n <= 1 { return [] }
        var route = [0]
        var left = Array(1..<n)
        var current = 0
        while !left.isEmpty {
            var bestPos = 0
            for pos in 1..<left.count where d[current][left[pos]] < d[current][left[bestPos]] {
                bestPos = pos
            }
            current = left.remove(at: bestPos)
            route.append(current)
        }
        if n > 3 {
            var improved = true
            var rounds = 0
            while improved && rounds < 50 {
                improved = false
                rounds += 1
                for i in 1..<(n - 1) {
                    for j in (i + 1)..<n {
                        let a = route[i - 1]
                        let b = route[i]
                        let c = route[j]
                        let e = route[(j + 1) % n]
                        if d[a][c] + d[b][e] < d[a][b] + d[c][e] {
                            route[i...j].reverse()
                            improved = true
                        }
                    }
                }
            }
        }
        var visit = Array(route.dropFirst())
        // نبدأ من الاتجاه اللي أول وقفة فيه أقرب للباب
        if let first = visit.first, let last = visit.last, d[0][last] < d[0][first] {
            visit.reverse()
        }
        return visit
    }
}

// MARK: - خريطة المخزن (أبعاد تقريبية بالمتر)

struct WarehouseBox {
    var x0: Double
    var y0: Double
    var x1: Double
    var y1: Double
}

struct WarehouseLayout {
    static let bayLength = 2.7
    static let cell = 0.5
    static let width = 16.0
    static let doorX = 7.8
    static let doorY = 0.25

    struct Rack {
        var zone: ShelfZone
        var box: WarehouseBox
    }

    var racks: [Rack] = []
    var depth: Double = 27
    var nx: Int = 0
    var ny: Int = 0
    private var blocked: [Bool] = []

    init(zones: [ShelfZone]) {
        func zone(_ place: ShelfPlace) -> ShelfZone? {
            zones.first { $0.place == place && $0.bays > 0 }
        }
        let len = WarehouseLayout.bayLength
        var list: [Rack] = []
        var endY = 0.0

        if let z = zone(.leftWall) {
            let end = 2.5 + Double(z.bays) * len
            list.append(Rack(zone: z, box: WarehouseBox(x0: 0, y0: 2.5, x1: 1.0, y1: end)))
            endY = max(endY, end)
        }
        if let z = zone(.rightWall) {
            let end = 2.5 + Double(z.bays) * len
            list.append(Rack(zone: z, box: WarehouseBox(x0: WarehouseLayout.width - 1.0, y0: 2.5, x1: WarehouseLayout.width, y1: end)))
            endY = max(endY, end)
        }
        if let z = zone(.islandLeft) {
            let end = 4.5 + Double(z.bays) * len
            list.append(Rack(zone: z, box: WarehouseBox(x0: 4.5, y0: 4.5, x1: 6.3, y1: end)))
            endY = max(endY, end)
        }
        if let z = zone(.islandRight) {
            let end = 4.5 + Double(z.bays) * len
            list.append(Rack(zone: z, box: WarehouseBox(x0: 9.0, y0: 4.5, x1: 10.8, y1: end)))
            endY = max(endY, end)
        }
        if endY == 0 { endY = 20 }

        var totalDepth = endY + 1.8
        if let z = zone(.backWall) {
            let backY = endY + 1.8
            let length = Double(z.bays) * len
            let x0 = max(1.0, (WarehouseLayout.width - length) / 2)
            list.append(Rack(zone: z, box: WarehouseBox(x0: x0, y0: backY, x1: x0 + length, y1: backY + 1.0)))
            totalDepth = backY + 1.0
        }

        let cell = WarehouseLayout.cell
        let gridX = Int(ceil(WarehouseLayout.width / cell))
        let gridY = Int(ceil(totalDepth / cell))
        var grid = [Bool](repeating: false, count: gridX * gridY)
        for iy in 0..<gridY {
            for ix in 0..<gridX {
                let cx = (Double(ix) + 0.5) * cell
                let cy = (Double(iy) + 0.5) * cell
                for rack in list where cx > rack.box.x0 && cx < rack.box.x1 && cy > rack.box.y0 && cy < rack.box.y1 {
                    grid[iy * gridX + ix] = true
                    break
                }
            }
        }

        racks = list
        depth = totalDepth
        nx = gridX
        ny = gridY
        blocked = grid
    }

    func cellIndex(x: Double, y: Double) -> Int? {
        let ix = Int(floor(x / WarehouseLayout.cell))
        let iy = Int(floor(y / WarehouseLayout.cell))
        guard ix >= 0, iy >= 0, ix < nx, iy < ny else { return nil }
        return iy * nx + ix
    }

    func center(of cell: Int) -> (x: Double, y: Double) {
        let ix = cell % nx
        let iy = cell / nx
        return ((Double(ix) + 0.5) * WarehouseLayout.cell, (Double(iy) + 0.5) * WarehouseLayout.cell)
    }

    var doorCell: Int? {
        guard let index = cellIndex(x: WarehouseLayout.doorX, y: WarehouseLayout.doorY), !blocked[index] else { return nil }
        return index
    }

    /// الخلايا اللي بتقف فيها عشان تجيب الصنف من الفتحة دي (الرف الأوسط ليه وشّين).
    func accessCells(for zone: ShelfZone, bay: Int) -> [Int] {
        guard let rack = racks.first(where: { $0.zone.id == zone.id }) else { return [] }
        let count = max(zone.bays, 1)
        let number = bay <= 0 ? (count + 1) / 2 : min(bay, count)
        let position = zone.reversed ? count - number : number - 1
        let along = (Double(position) + 0.5) * WarehouseLayout.bayLength
        let h = WarehouseLayout.cell * 0.5
        let box = rack.box
        var points: [(Double, Double)] = []
        switch zone.place {
        case .leftWall:
            points = [(box.x1 + h, box.y0 + along)]
        case .rightWall:
            points = [(box.x0 - h, box.y0 + along)]
        case .islandLeft, .islandRight:
            points = [(box.x0 - h, box.y0 + along), (box.x1 + h, box.y0 + along)]
        case .backWall:
            points = [(box.x0 + along, box.y0 - h)]
        case .unmapped:
            return []
        }
        var cells: [Int] = []
        for point in points {
            if let index = cellIndex(x: point.0, y: point.1), !blocked[index] { cells.append(index) }
        }
        return cells
    }

    /// بحث بالعرض (خطوة = نص متر) من خلية لكل الخلايا اللي ممكن تمشي فيها.
    func bfs(from start: Int) -> (dist: [Int], parent: [Int]) {
        var dist = [Int](repeating: -1, count: nx * ny)
        var parent = [Int](repeating: -1, count: nx * ny)
        guard start >= 0, start < dist.count else { return (dist, parent) }
        var queue = [start]
        var head = 0
        dist[start] = 0
        let moves = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        while head < queue.count {
            let current = queue[head]
            head += 1
            let x = current % nx
            let y = current / nx
            for move in moves {
                let X = x + move.0
                let Y = y + move.1
                if X < 0 || Y < 0 || X >= nx || Y >= ny { continue }
                let next = Y * nx + X
                if blocked[next] || dist[next] >= 0 { continue }
                dist[next] = dist[current] + 1
                parent[next] = current
                queue.append(next)
            }
        }
        return (dist, parent)
    }

    func reconstruct(parent: [Int], from: Int, to: Int) -> [Int] {
        var out: [Int] = []
        var current = to
        var guardCount = 0
        while current != from && current >= 0 && guardCount < parent.count {
            out.append(current)
            current = parent[current]
            guardCount += 1
        }
        out.append(from)
        return out.reversed()
    }
}

// MARK: - رسم الخريطة

struct WarehouseMapView: View {
    let zones: [ShelfZone]
    var plan: RoutePlan? = nil

    var body: some View {
        let layout = WarehouseLayout(zones: zones)
        let ratio = CGFloat(WarehouseLayout.width / layout.depth)
        Canvas { context, size in
            let s = size.width / CGFloat(WarehouseLayout.width)
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: CGFloat(x) * s, y: size.height - CGFloat(y) * s)
            }

            for rack in layout.racks {
                let b = rack.box
                let rect = CGRect(
                    x: CGFloat(b.x0) * s,
                    y: size.height - CGFloat(b.y1) * s,
                    width: CGFloat(b.x1 - b.x0) * s,
                    height: CGFloat(b.y1 - b.y0) * s
                )
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Color.teal.opacity(0.30)))
                context.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(Color.teal), lineWidth: 1)

                let bays = rack.zone.bays
                if bays > 1 {
                    var lines = Path()
                    for k in 1..<bays {
                        let t = Double(k) * WarehouseLayout.bayLength
                        if rack.zone.place == .backWall {
                            let p1 = point(b.x0 + t, b.y0)
                            let p2 = point(b.x0 + t, b.y1)
                            lines.move(to: p1)
                            lines.addLine(to: p2)
                        } else {
                            let p1 = point(b.x0, b.y0 + t)
                            let p2 = point(b.x1, b.y0 + t)
                            lines.move(to: p1)
                            lines.addLine(to: p2)
                        }
                    }
                    context.stroke(lines, with: .color(Color.teal.opacity(0.6)), lineWidth: 0.5)
                }

                let label = Text(rack.zone.name.trimmed.uppercased()).font(.caption.bold())
                context.draw(label, at: CGPoint(x: rect.midX, y: rect.midY))
            }

            let door = point(WarehouseLayout.doorX, WarehouseLayout.doorY)
            context.fill(Path(ellipseIn: CGRect(x: door.x - 6, y: door.y - 6, width: 12, height: 12)), with: .color(Color.orange))
            context.draw(Text("الباب").font(.caption2.bold()), at: CGPoint(x: door.x, y: door.y - 16))

            if let route = plan, route.pathCells.count > 1 {
                var path = Path()
                for (i, cell) in route.pathCells.enumerated() {
                    let c = layout.center(of: cell)
                    let p = point(c.x, c.y)
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                context.stroke(path, with: .color(Color.orange), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

                for (i, cell) in route.stopCells.enumerated() {
                    let c = layout.center(of: cell)
                    let p = point(c.x, c.y)
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .color(Color.red))
                    context.draw(Text(String(i + 1)).font(.caption2.bold()).foregroundColor(.white), at: p)
                }
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// شاشة بتعرض مسار فاتورة التجهيز على الخريطة.
struct RouteMapSheet: View {
    @Environment(\.dismiss) private var dismiss
    let shelves: [String]

    private var plan: RoutePlan { ShelfRoute.plan(shelves, withPath: true) }

    var body: some View {
        let current = plan
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    WarehouseMapView(zones: ShelfRoute.load(), plan: current)

                    if current.stopLabels.isEmpty {
                        Text("مفيش أصناف ليها مكان رف على الخريطة لسه.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(current.stopLabels.count) وقفة، حوالي \(Int(Double(current.steps) * WarehouseLayout.cell)) متر ذهاب وعودة.")
                            .font(.subheadline.weight(.semibold))
                        Text(current.stopLabels.enumerated().map { String($0.offset + 1) + ". " + $0.element }.joined(separator: "   "))
                            .font(.callout.monospaced())
                    }
                }
                .padding()
            }
            .navigationTitle("مسار التجهيز")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("تم") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - شاشة ضبط المناطق

struct ShelfRouteView: View {
    @State private var zones: [ShelfZone] = ShelfRoute.load()
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                WarehouseMapView(zones: zones)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } header: {
                Text("شكل المخزن (تقريبي)")
            } footer: {
                Text("الباب تحت. الرسم تقريبي، والمسافات بتتحسب منه، فاضبط عدد الفتحات لكل رف.")
            }

            Section {
                ForEach($zones) { $zone in
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("الاسم", text: $zone.name)
                            .font(.headline.monospaced())
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        Picker("مكانه على الخريطة", selection: $zone.place) {
                            ForEach(ShelfPlace.allCases) { place in
                                Text(place.title).tag(place)
                            }
                        }
                        Stepper("عدد الفتحات: \(zone.bays)", value: $zone.bays, in: 1...30)
                        Toggle("الفتحة 1 عند الطرف البعيد", isOn: $zone.reversed)
                            .font(.subheadline)
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { zones.remove(atOffsets: $0) }
            } header: {
                Text("المناطق")
            } footer: {
                Text("اكتب مكان الصنف: المنطقة + رقم الفتحة + الدور، مثلًا L5-2 أو C1-3-1. الفتحة 1 المفروض تكون الأقرب للباب (وفي الحيط الخلفي أقصى الشمال)، ولو العكس شغّل «الفتحة 1 عند الطرف البعيد». الدور 1 تحت، 2 في النص، 3 فوق.")
            }

            Section("إضافة منطقة") {
                HStack {
                    TextField("اسم المنطقة (مثلًا D)", text: $newName)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Button("إضافة") {
                        let name = newName.trimmed.uppercased()
                        guard !name.isEmpty, !zones.contains(where: { $0.name.trimmed.uppercased() == name }) else { return }
                        zones.append(ShelfZone(name: name))
                        newName = ""
                    }
                    .disabled(newName.trimmed.isEmpty)
                }
            }

            Section {
                Button("رجوع للإعدادات الافتراضية", role: .destructive) {
                    zones = ShelfRoute.defaultZones
                }
            }
        }
        .navigationTitle("مسار الأرفف")
        .onChange(of: zones) { _, newValue in ShelfRoute.save(newValue) }
    }
}
