import UIKit
import SwiftUI

enum PlanEditMode { case rooms, openings }

/// Das eine Bild: Grundstück, Garten und Haus maßstäblich.
/// Modus Räume & Garten: Wände ziehen (beide Nachbarn ändern sich), Räume gedrückt halten und tauschen,
/// Flächen antippen und verschieben. Modus Türen & Fenster: antippen, entlang der Wand ziehen, neu anlegen.
struct FloorPlanCanvas: View {
    let editor: PlanEditor
    let floor: Int
    let pointsPerMeter: CGFloat
    /// Programm-IDs von Räumen, die rot umrandet werden (Prüfergebnis).
    var flaggedRoomIDs: Set<String> = []
    var mode: PlanEditMode = .rooms
    var showFurniture: Bool = true
    var onSelectOpening: (Opening) -> Void = { _ in }

    /// Wände bleiben während des Ziehens dieselben Ansichten, auch wenn sich Linien dabei treffen.
    @State private var frozenWalls: [HouseEditing.Wall]?
    @State private var draggedWall: Int?
    @State private var swapTarget: Room?
    @State private var movingHouse = false

    private var project: Project { editor.project }
    private var variant: Variant { editor.variant }

    private var size: CGSize {
        CGSize(width: project.plotWidth * pointsPerMeter, height: project.plotDepth * pointsPerMeter)
    }

    /// Ab dieser Vergrößerung lohnen sich Möbel und Wandgriffe.
    private var detailed: Bool { pointsPerMeter >= 18 }

    var body: some View {
        let planRooms = variant.planRooms(floor: floor)
        let walls = WallBuilder.walls(rooms: planRooms)
        let detached = Set(variant.detachedOpenings(floor: floor).map { ObjectIdentifier($0) })
        let attached = (variant.openings ?? []).filter { $0.floor == floor && !detached.contains(ObjectIdentifier($0)) }
        let editingOpenings = mode == .openings
        let floorRooms = editor.rooms(floor: floor)

        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .frame(width: size.width, height: size.height)
                .onTapGesture { editor.selection = nil }
            sitePlan
            grid
            Rectangle()
                .strokeBorder(.primary, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)
            streetLabel

            ForEach(variant.outdoorAreas ?? []) { area in
                AreaElement(area: area, editor: editor, pointsPerMeter: pointsPerMeter,
                            selected: editor.selection == .area(area))
                    .allowsHitTesting(!editingOpenings)
            }

            architecture(rooms: planRooms, openings: attached.map(\.spec))

            ForEach(floorRooms) { room in
                RoomElement(room: room, editor: editor, floor: floor, pointsPerMeter: pointsPerMeter,
                            flagged: isFlagged(room), selected: editor.selection == .room(room),
                            resizing: editor.resizing.contains { $0 === room },
                            isSwapTarget: swapTarget === room, swapTarget: $swapTarget)
                    .allowsHitTesting(!editingOpenings)
            }

            if !editingOpenings {
                wallHandles
                houseGrip(rooms: floorRooms)
                if case .area(let area)? = editor.selection, !area.isLocked {
                    AreaResizeHandles(area: area, editor: editor, pointsPerMeter: pointsPerMeter)
                }
            }

            if editingOpenings {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: size.width, height: size.height)
                    .onTapGesture { location in
                        editor.addOpening(at: CGPoint(x: location.x / pointsPerMeter, y: location.y / pointsPerMeter), floor: floor)
                    }
                ForEach(attached) { opening in
                    OpeningHandle(opening: opening, walls: walls, pointsPerMeter: pointsPerMeter,
                                  onTap: { onSelectOpening(opening) }, onBegin: editor.begin, onEnd: editor.end)
                }
            }

            NorthArrow(degrees: project.northDegrees)
                .offset(x: size.width - 40, y: 8)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
    }

    static let space = "floorPlan"
    /// Überstand der Architektur-Zeichnung über das Grundstück in Metern (≥ halbe Außenwanddicke).
    static let wallOutset: CGFloat = 0.25

    // MARK: Wände ziehen

    @ViewBuilder
    private var wallHandles: some View {
        let list = frozenWalls ?? editor.walls(floor: floor)
        ForEach(Array(list.enumerated()), id: \.offset) { index, wall in
            let active = draggedWall == index
            let coord = active ? (editor.activeWall?.coord ?? wall.coord) : wall.coord
            WallHandle(wall: wall, coord: coord, pointsPerMeter: pointsPerMeter, active: active, showGrip: detailed)
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                        .onChanged { value in
                            if draggedWall == nil {
                                guard editor.startWallDrag(wall, floor: floor) else { return }
                                frozenWalls = list
                                draggedWall = index
                            }
                            guard draggedWall == index else { return }
                            let delta = (wall.axis == .vertical ? value.translation.width : value.translation.height) / pointsPerMeter
                            editor.updateWallDrag(to: wall.coord + delta)
                        }
                        .onEnded { _ in
                            guard draggedWall == index else { return }
                            editor.endWallDrag()
                            draggedWall = nil
                            frozenWalls = nil
                        }
                )
        }
        .sensoryFeedback(.selection, trigger: editor.activeWall?.coord)
    }

    // MARK: Ganzes Haus verschieben

    @ViewBuilder
    private func houseGrip(rooms: [Room]) -> some View {
        if let bounds = HouseEditing.bounds(rooms.map { PlanEditor.edit($0).rect }), !rooms.contains(where: \.isLocked) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(movingHouse ? Color.accentColor : Color.accentColor.opacity(0.85), in: Circle())
                .shadow(radius: 2)
                .contentShape(Circle().inset(by: -8))
                .accessibilityLabel("Haus verschieben")
                .offset(x: bounds.minX * pointsPerMeter - 15, y: bounds.minY * pointsPerMeter - 38)
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
                        .onChanged { value in
                            if !movingHouse {
                                guard editor.startHouseDrag() else { return }
                                movingHouse = true
                            }
                            editor.updateHouseDrag(translation: CGSize(width: value.translation.width / pointsPerMeter,
                                                                       height: value.translation.height / pointsPerMeter))
                        }
                        .onEnded { _ in
                            editor.endHouseDrag()
                            movingHouse = false
                        }
                )
        }
    }

    /// Wände, Öffnungen und Möbel des Geschosses in Lagekoordinaten (keine Einpassung).
    private func architecture(rooms: [PlanRoom], openings: [OpeningSpec]) -> some View {
        let drawing = PlanDrawing.make(rooms: rooms, openings: openings, showFurniture: showFurniture && detailed)
        let flaggedKeys = Set(rooms.map(\.key).filter { flaggedRoomIDs.contains($0) })
        let scale = pointsPerMeter
        // Rand um die Zeichenfläche, damit Außenwände an x/y = 0 nicht abgeschnitten werden.
        let outset = Self.wallOutset * scale
        return Canvas { context, _ in
            var ctx = context
            let transform = CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: outset, y: outset))
            ArchitecturalRenderer.draw(drawing, in: &ctx, transform: transform,
                                       flaggedKeys: flaggedKeys, showLabels: false)
        }
        .frame(width: size.width + 2 * outset, height: size.height + 2 * outset)
        .offset(x: -outset, y: -outset)
        .allowsHitTesting(false)
    }

    private func isFlagged(_ room: Room) -> Bool {
        guard let id = room.programID else { return false }
        return flaggedRoomIDs.contains(id)
    }

    /// „Straße“ außen an der Straßenseite, damit klar ist, wie herum das Bild liegt.
    private var streetLabel: some View {
        let side = project.streetSide
        let vertical = side == .left || side == .right
        let x: CGFloat = side == .left ? -12 : side == .right ? size.width + 12 : size.width / 2
        let y: CGFloat = side == .top ? -12 : side == .bottom ? size.height + 12 : size.height / 2
        return Text("Straße")
            .font(.caption2.bold())
            .foregroundStyle(.secondary)
            .fixedSize()
            .rotationEffect(.degrees(vertical ? -90 : 0))
            .position(x: x, y: y)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var sitePlan: some View {
        if project.sitePlanAsBackground, let data = project.sitePlanImage, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: project.sitePlanWidthMeters * pointsPerMeter)
                .opacity(project.sitePlanOpacity)
                .offset(x: project.sitePlanOffsetX * pointsPerMeter, y: project.sitePlanOffsetY * pointsPerMeter)
                .allowsHitTesting(false)
        }
    }

    private var grid: some View {
        Canvas { context, canvasSize in
            var minor = Path()
            var major = Path()
            let columns = Int(project.plotWidth.rounded(.up))
            let rows = Int(project.plotDepth.rounded(.up))
            for i in 0...max(columns, 0) {
                let x = CGFloat(i) * pointsPerMeter
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: canvasSize.height))
                if i % 5 == 0 { major.addPath(line) } else { minor.addPath(line) }
            }
            for j in 0...max(rows, 0) {
                let y = CGFloat(j) * pointsPerMeter
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: canvasSize.width, y: y))
                if j % 5 == 0 { major.addPath(line) } else { minor.addPath(line) }
            }
            context.stroke(minor, with: .color(.gray.opacity(0.15)), lineWidth: 0.5)
            context.stroke(major, with: .color(.gray.opacity(0.35)), lineWidth: 1)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

/// „4,25 × 3,50 m“.
enum PlanFormat {
    static func meters(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "de_DE")))
    }

    static func size(_ width: Double, _ depth: Double) -> String {
        "\(meters(width)) × \(meters(depth)) m"
    }
}

/// Ein Raum im Bild: antippen wählt aus, gedrückt halten und ziehen tauscht ihn mit einem anderen.
private struct RoomElement: View {
    let room: Room
    let editor: PlanEditor
    let floor: Int
    let pointsPerMeter: CGFloat
    let flagged: Bool
    let selected: Bool
    let resizing: Bool
    let isSwapTarget: Bool
    @Binding var swapTarget: Room?

    private struct Lift: Equatable {
        var active = false
        var translation: CGSize = .zero
    }

    @GestureState private var lift = Lift()

    var body: some View {
        let stroke: Color = flagged ? .red : (selected || isSwapTarget || lift.active) ? .accentColor : .clear
        ZStack {
            Rectangle().fill(lift.active ? Color.accentColor.opacity(0.25) : isSwapTarget ? Color.accentColor.opacity(0.15) : .clear)
            Rectangle().strokeBorder(stroke, lineWidth: flagged ? 4 : 3)
            VStack(spacing: 2) {
                HStack(spacing: 3) {
                    if room.isLocked { Image(systemName: "lock.fill").font(.system(size: 9)) }
                    Text(room.name).font(.caption.bold())
                }
                .foregroundStyle(ArchitecturalRenderer.labelColor)
                Text(resizing || selected ? PlanFormat.size(room.width, room.depth) : "\(PromptBuilder.format(room.area)) m²")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(resizing ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ArchitecturalRenderer.labelColor.opacity(0.7)))
            }
            .padding(2)
            .minimumScaleFactor(0.5)
        }
        .frame(width: max(room.width * pointsPerMeter, 1), height: max(room.depth * pointsPerMeter, 1))
        .contentShape(Rectangle())
        .shadow(radius: lift.active ? 6 : 0)
        .offset(x: room.x * pointsPerMeter + lift.translation.width, y: room.y * pointsPerMeter + lift.translation.height)
        .zIndex(lift.active ? 10 : 0)
        .onTapGesture { editor.selection = selected ? nil : .room(room) }
        .gesture(room.isLocked ? nil : swapGesture)
        .sensoryFeedback(.impact, trigger: lift.active) { _, now in now }
        .onChange(of: lift.active) { _, active in if !active { swapTarget = nil } }
        .accessibilityLabel("\(room.name), \(PlanFormat.size(room.width, room.depth))")
    }

    private var swapGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(FloorPlanCanvas.space)))
            .updating($lift) { value, state, _ in
                if case .second(true, let drag) = value {
                    state = Lift(active: true, translation: drag?.translation ?? .zero)
                }
            }
            .onChanged { value in
                if case .second(true, let drag?) = value {
                    let target = editor.room(at: point(drag.location), floor: floor, except: room)
                    if target !== swapTarget { swapTarget = (target?.isLocked ?? true) ? nil : target }
                }
            }
            .onEnded { value in
                if case .second(true, let drag?) = value,
                   let target = editor.room(at: point(drag.location), floor: floor, except: room) {
                    editor.swap(room, target)
                }
                swapTarget = nil
            }
    }

    private func point(_ location: CGPoint) -> CGPoint {
        CGPoint(x: location.x / pointsPerMeter, y: location.y / pointsPerMeter)
    }
}

/// Ziehbares Wandstück: unsichtbare Greiffläche, bei genug Vergrößerung mit kleinem Griff.
private struct WallHandle: View {
    let wall: HouseEditing.Wall
    let coord: CGFloat
    let pointsPerMeter: CGFloat
    let active: Bool
    let showGrip: Bool

    var body: some View {
        let length = (wall.hi - wall.lo) * pointsPerMeter
        // An den Enden etwas kürzer, damit sich Griffe an Ecken nicht überdecken.
        let reach = max(length - min(24, length * 0.4), 8)
        let thickness: CGFloat = 26
        let vertical = wall.axis == .vertical
        let center = CGPoint(x: (vertical ? coord : (wall.lo + wall.hi) / 2) * pointsPerMeter,
                             y: (vertical ? (wall.lo + wall.hi) / 2 : coord) * pointsPerMeter)
        ZStack {
            if active {
                Rectangle().fill(Color.accentColor)
                    .frame(width: vertical ? 4 : length, height: vertical ? length : 4)
            } else if showGrip {
                Capsule().fill(Color.accentColor.opacity(0.75))
                    .frame(width: vertical ? 5 : min(22, reach), height: vertical ? min(22, reach) : 5)
            }
        }
        .frame(width: vertical ? thickness : reach, height: vertical ? reach : thickness)
        .contentShape(Rectangle())
        .offset(x: center.x - (vertical ? thickness : reach) / 2, y: center.y - (vertical ? reach : thickness) / 2)
        .accessibilityLabel("Wand verschieben")
    }
}

/// Eine Außenfläche: antippen wählt aus; ist sie ausgewählt, lässt sie sich ziehen und rastet ein.
private struct AreaElement: View {
    let area: OutdoorArea
    let editor: PlanEditor
    let pointsPerMeter: CGFloat
    let selected: Bool

    @State private var start: CGRect?

    var body: some View {
        ZStack {
            Rectangle().fill(area.kind.color.opacity(0.35))
            Rectangle().strokeBorder(selected ? Color.accentColor : area.kind.color, lineWidth: selected ? 3 : 2)
            // Schmale Streifen (Hecken) bleiben ohne Beschriftung.
            if min(area.width, area.depth) * pointsPerMeter >= 26 { VStack(spacing: 2) {
                HStack(spacing: 3) {
                    if area.isLocked { Image(systemName: "lock.fill").font(.system(size: 9)) }
                    Text(area.name).font(.caption.bold())
                }
                Text(selected ? PlanFormat.size(area.width, area.depth) : "\(PromptBuilder.format(area.area)) m²")
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(2)
            .minimumScaleFactor(0.5) }
        }
        .frame(width: max(area.width * pointsPerMeter, 1), height: max(area.depth * pointsPerMeter, 1))
        .contentShape(Rectangle())
        .offset(x: area.x * pointsPerMeter, y: area.y * pointsPerMeter)
        .onTapGesture { editor.selection = selected ? nil : .area(area) }
        .gesture(selected && !area.isLocked ? drag : nil)
        .accessibilityLabel("\(area.name), \(PlanFormat.size(area.width, area.depth))")
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(FloorPlanCanvas.space))
            .onChanged { value in
                if start == nil {
                    editor.begin()
                    start = CGRect(x: area.x, y: area.y, width: area.width, height: area.depth)
                }
                guard let start else { return }
                let raw = start.offsetBy(dx: value.translation.width / pointsPerMeter, dy: value.translation.height / pointsPerMeter)
                PlanEditor.set(area, AreaEditing.moved(raw, guides: editor.guides(for: area), plot: editor.plot))
            }
            .onEnded { _ in
                start = nil
                editor.end()
            }
    }
}

/// Vier Eckgriffe der ausgewählten Fläche zum Ändern der Größe.
private struct AreaResizeHandles: View {
    let area: OutdoorArea
    let editor: PlanEditor
    let pointsPerMeter: CGFloat

    @State private var start: CGRect?

    var body: some View {
        ForEach(Array(AreaEditing.Corner.allCases.enumerated()), id: \.offset) { _, corner in
            let x = (corner == .topLeft || corner == .bottomLeft ? area.x : area.x + area.width) * pointsPerMeter
            let y = (corner == .topLeft || corner == .topRight ? area.y : area.y + area.depth) * pointsPerMeter
            Circle()
                .fill(.white)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2.5))
                .frame(width: 18, height: 18)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
                .offset(x: x - 18, y: y - 18)
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(FloorPlanCanvas.space))
                        .onChanged { value in
                            if start == nil {
                                editor.begin()
                                start = CGRect(x: area.x, y: area.y, width: area.width, height: area.depth)
                            }
                            guard let start else { return }
                            let point = CGPoint(x: value.location.x / pointsPerMeter, y: value.location.y / pointsPerMeter)
                            PlanEditor.set(area, AreaEditing.resized(start, corner: corner, to: point,
                                                                     guides: editor.guides(for: area), plot: editor.plot))
                        }
                        .onEnded { _ in
                            start = nil
                            editor.end()
                        }
                )
                .accessibilityLabel("Größe ändern")
        }
    }
}

/// Unsichtbare Tipp- und Ziehfläche über einer Öffnung; Ziehen verschiebt sie entlang ihrer Wand.
private struct OpeningHandle: View {
    let opening: Opening
    let walls: [WallSegment]
    let pointsPerMeter: CGFloat

    var onTap: () -> Void
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    @State private var dragStart: OpeningSpec?
    @State private var dragWall: WallSegment?

    var body: some View {
        let spec = opening.spec
        let wall = OpeningEditing.wall(for: spec, in: walls)
        let thickness = wall?.kind == .interior ? ArchitecturalRenderer.interiorThickness : ArchitecturalRenderer.exteriorThickness
        let along = max(spec.width * pointsPerMeter, 30)
        let across = max(max(thickness, 0.5) * pointsPerMeter, 30)
        let w = spec.axis == .horizontal ? along : across
        let h = spec.axis == .horizontal ? across : along
        Color.clear
            .contentShape(Rectangle())
            .frame(width: w, height: h)
            .offset(x: spec.center.x * pointsPerMeter - w / 2, y: spec.center.y * pointsPerMeter - h / 2)
            .onTapGesture(perform: onTap)
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(FloorPlanCanvas.space))
                    .onChanged { value in
                        if dragStart == nil {
                            onBegin()
                            dragStart = spec
                            dragWall = wall
                        }
                        guard let start = dragStart else { return }
                        let delta = (start.axis == .horizontal ? value.translation.width : value.translation.height) / pointsPerMeter
                        let moved = OpeningEditing.moved(start, by: delta, on: dragWall)
                        if Double(moved.center.x) != opening.x { opening.x = Double(moved.center.x) }
                        if Double(moved.center.y) != opening.y { opening.y = Double(moved.center.y) }
                    }
                    .onEnded { _ in
                        dragStart = nil
                        dragWall = nil
                        onEnd()
                    }
            )
    }
}

private struct NorthArrow: View {
    let degrees: Double

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "location.north.fill")
            Text("N").font(.caption2.bold())
        }
        .rotationEffect(.degrees(degrees))
        .frame(width: 32, height: 32)
        .allowsHitTesting(false)
    }
}

extension OutdoorKind {
    var color: Color {
        switch self {
        case .lawn, .bed: .green
        case .terrace: .orange
        case .driveway, .parking, .path: .gray
        case .carport, .garage, .shed: .brown
        case .pool: .blue
        case .other: .purple
        }
    }
}
