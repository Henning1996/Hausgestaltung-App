import SceneKit
import SwiftUI

/// Der Grundriss eines Geschosses als aufgeschnittenes 3D-Modell: drehen, verschieben, zoomen.
struct FloorPlan3DView: View {
    let project: Project
    let variant: Variant
    let floor: Int
    let showFurniture: Bool

    @State private var stage = FloorPlan3DStage()
    @AppStorage("plan3DLowWalls") private var lowWalls = false

    var body: some View {
        let model = variant.floorPlan3D(project: project, floor: floor, showFurniture: showFurniture, lowWalls: lowWalls)
        ZStack {
            if model.isEmpty {
                ContentUnavailableView("Noch keine Räume", systemImage: "cube",
                                       description: Text("In diesem Geschoss gibt es noch nichts zu zeigen. Räume legt ihr in 2D an."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.secondarySystemBackground))
            } else {
                FloorPlan3DCanvas(stage: stage)
                    .overlay(alignment: .topTrailing) { controls }
                    .overlay(alignment: .bottom) {
                        Text("Ein Finger dreht, zwei Finger verschieben, Spreizen zoomt.")
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 10)
                            .allowsHitTesting(false)
                    }
            }
        }
        .onAppear { stage.show(model, resetCamera: true) }
        .onChange(of: model) { old, new in
            // Anderes Geschoss oder anderer Umriss: Kamera neu ausrichten; sonst bleibt der Blick stehen.
            stage.show(new, resetCamera: old.footprint != new.footprint)
        }
    }

    private var controls: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 0) {
                Button("Schräg") { stage.setView(.angled) }
                    .padding(.horizontal, 10).frame(height: 32)
                Divider().frame(height: 18)
                Button("Von oben") { stage.setView(.top) }
                    .padding(.horizontal, 10).frame(height: 32)
            }
            .background(.regularMaterial, in: Capsule())
            HStack(spacing: 0) {
                Button { stage.zoom(by: 1 / 1.3) } label: { Image(systemName: "minus").frame(width: 36, height: 32) }
                    .accessibilityLabel("Kleiner")
                Divider().frame(height: 18)
                Button { stage.zoom(by: 1.3) } label: { Image(systemName: "plus").frame(width: 36, height: 32) }
                    .accessibilityLabel("Größer")
            }
            .background(.regularMaterial, in: Capsule())
            Button { lowWalls.toggle() } label: {
                Label(lowWalls ? "Wände hoch" : "Wände niedrig", systemImage: lowWalls ? "arrow.up.to.line" : "arrow.down.to.line")
                    .padding(.horizontal, 10).frame(height: 32)
            }
            .background(.regularMaterial, in: Capsule())
            .accessibilityHint("Niedrige Wände geben den Blick in die Räume frei")
        }
        .font(.footnote.weight(.semibold))
        .padding(8)
    }
}

/// Die SceneKit-Szene des 3D-Grundrisses; bleibt beim Ändern erhalten, damit die Kamera stehen bleibt.
@MainActor
final class FloorPlan3DStage {
    enum Viewpoint { case angled, top }

    let scene = SCNScene()
    private let content = SCNNode()
    private let cameraNode = SCNNode()
    private let sunNode = SCNNode()
    private var target = SCNVector3Zero
    private var reach: Float = 12
    private var viewpoint = Viewpoint.angled
    /// Breite durch Höhe des Bildes.
    private var aspect: Float = 0.75
    weak var view: SCNView?

    init() {
        scene.background.contents = UIColor(white: 0.97, alpha: 1)
        scene.rootNode.addChildNode(content)
        let camera = SCNCamera()
        camera.zNear = 0.2
        camera.zFar = 500
        camera.fieldOfView = 38
        // Weiche Schatten in Ecken und unter Möbeln.
        camera.screenSpaceAmbientOcclusionIntensity = 0.8
        camera.screenSpaceAmbientOcclusionRadius = 0.6
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 850
        sun.color = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
        sun.castsShadow = true
        sun.shadowMode = .forward
        sun.shadowColor = UIColor.black.withAlphaComponent(0.32)
        sun.shadowRadius = 5
        sun.shadowSampleCount = 16
        sun.shadowBias = 12
        sun.shadowMapSize = CGSize(width: 4096, height: 4096)
        sun.automaticallyAdjustsShadowProjection = true
        sunNode.light = sun
        scene.rootNode.addChildNode(sunNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 520
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)
    }

    func show(_ model: FloorPlan3D, resetCamera: Bool) {
        content.childNodes.forEach { $0.removeFromParentNode() }
        for group in [model.site, model.floors, model.walls, model.furniture] {
            // Ein Knoten je Gruppe: weniger Zeichenaufrufe.
            content.addChildNode(Self.node(for: group).flattenedClone())
        }
        guard !model.isEmpty else { return }
        target = SCNVector3(Float(model.footprint.midX), Float(model.wallHeight) * 0.3, Float(model.footprint.midY))
        reach = Float(max(model.footprint.width, model.footprint.height, 6))
        sunNode.position = SCNVector3(target.x - 30, 60, target.z + 22)
        sunNode.look(at: target)
        if resetCamera { setView(viewpoint, animated: false) }
    }

    func setView(_ viewpoint: Viewpoint, animated: Bool = true) {
        self.viewpoint = viewpoint
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.45 : 0
        // Im Hochformat ist das Bild schmal: weiter weg, damit das ganze Haus hineinpasst.
        let distance: Float
        switch viewpoint {
        case .angled:
            distance = reach * max(1.8, 2.1 / aspect)
            cameraNode.position = SCNVector3(target.x + distance * 0.30, target.y + distance * 0.74, target.z + distance * 0.60)
        case .top:
            // Fast senkrecht: genau von oben verliert die Drehsteuerung die Richtung.
            distance = reach * max(1.75, 1.75 / aspect)
            cameraNode.position = SCNVector3(target.x, target.y + distance, target.z + distance * 0.02)
        }
        cameraNode.look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        view?.pointOfView = cameraNode
        SCNTransaction.commit()
        view?.defaultCameraController.target = target
    }

    /// Das Bild hat eine neue Form (erstes Erscheinen, Gerät gedreht): Kamera neu einpassen.
    func layout(size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        let new = Float(size.width / size.height)
        guard abs(new - aspect) > 0.02 else { return }
        aspect = new
        setView(viewpoint, animated: false)
    }

    /// Näher heran (Faktor > 1) oder weiter weg, entlang der Blickrichtung.
    func zoom(by factor: Float) {
        guard let view, let eye = view.pointOfView else { return }
        let from = eye.presentation.worldPosition
        let offset = SCNVector3(from.x - target.x, from.y - target.y, from.z - target.z)
        let length = (offset.x * offset.x + offset.y * offset.y + offset.z * offset.z).squareRoot()
        let wanted = min(max(length / factor, 2), reach * 6)
        let scale = wanted / max(length, 0.001)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.25
        eye.worldPosition = SCNVector3(target.x + offset.x * scale, target.y + offset.y * scale, target.z + offset.z * scale)
        SCNTransaction.commit()
    }

    // MARK: Geometrie

    private static func node(for solids: [Solid3D]) -> SCNNode {
        let group = SCNNode()
        for solid in solids {
            let w = CGFloat(solid.max.x - solid.min.x), h = CGFloat(solid.max.y - solid.min.y), l = CGFloat(solid.max.z - solid.min.z)
            guard w > 0, h > 0, l > 0 else { continue }
            let geometry: SCNGeometry
            var scale = SCNVector3(1, 1, 1)
            switch solid.shape {
            case .box:
                geometry = SCNBox(width: w, height: h, length: l, chamferRadius: 0)
            case .cylinder:
                // Stehend, wenn höher als tief; sonst liegend mit der Achse nach vorn (Bullauge der Waschmaschine).
                let cylinder = SCNCylinder(radius: 0.5, height: 1)
                cylinder.radialSegmentCount = 24
                geometry = cylinder
                scale = SCNVector3(Float(w), Float(h), Float(l))
            case .sphere:
                let sphere = SCNSphere(radius: 0.5)
                sphere.segmentCount = 16
                geometry = sphere
                scale = SCNVector3(Float(w), Float(h), Float(l))
            }
            geometry.firstMaterial = material(solid.material, width: w, length: l)
            let node = SCNNode(geometry: geometry)
            node.scale = scale
            node.position = SCNVector3(Float(solid.min.x) + Float(w) / 2, Float(solid.min.y) + Float(h) / 2, Float(solid.min.z) + Float(l) / 2)
            node.castsShadow = solid.material != .glass
            group.addChildNode(node)
        }
        return group
    }

    private static var materials: [String: SCNMaterial] = [:]

    /// Einfarbige Oberflächen werden geteilt; gemusterte Böden bekommen je Fläche die passende Wiederholung.
    private static func material(_ kind: PlanMaterial3D, width: CGFloat, length: CGFloat) -> SCNMaterial {
        if kind.isPatterned, let pattern = PlanTextures.pattern(for: kind) {
            let material = SCNMaterial()
            material.lightingModel = .lambert
            material.diffuse.contents = pattern.image
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.diffuse.mipFilter = .linear
            material.diffuse.maxAnisotropy = 8
            material.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(width / pattern.meters), Float(length / pattern.meters), 1)
            return material
        }
        let key = String(describing: kind)
        if let cached = materials[key] { return cached }
        let material = SCNMaterial()
        material.lightingModel = .lambert
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: a) }
        switch kind {
        case .wall, .foundation: material.diffuse.contents = UIColor(white: 0.97, alpha: 1)
        case .innerWall: material.diffuse.contents = UIColor(white: 0.95, alpha: 1)
        case .wallCap: material.diffuse.contents = UIColor(white: 0.36, alpha: 1)
        case .glass:
            material.diffuse.contents = rgb(0.62, 0.80, 0.90, 0.35)
            material.isDoubleSided = true
            material.lightingModel = .constant
        case .frame: material.diffuse.contents = UIColor(white: 0.22, alpha: 1)
        case .door: material.diffuse.contents = rgb(0.93, 0.91, 0.87)
        case .concrete: material.diffuse.contents = UIColor(white: 0.66, alpha: 1)
        case .stairVoid: material.diffuse.contents = UIColor(white: 0.3, alpha: 1)
        case .bed: material.diffuse.contents = rgb(0.45, 0.33, 0.24)
        case .water: material.diffuse.contents = rgb(0.45, 0.72, 0.86)
        case .oak: material.diffuse.contents = rgb(0.80, 0.63, 0.42)
        case .darkWood: material.diffuse.contents = rgb(0.36, 0.26, 0.19)
        case .fabric: material.diffuse.contents = rgb(0.80, 0.74, 0.65)
        case .accent: material.diffuse.contents = rgb(0.66, 0.36, 0.24)
        case .linen: material.diffuse.contents = rgb(0.95, 0.93, 0.89)
        case .ceramic: material.diffuse.contents = UIColor(white: 0.98, alpha: 1)
        case .steel: material.diffuse.contents = rgb(0.72, 0.74, 0.76)
        case .worktop: material.diffuse.contents = UIColor(white: 0.93, alpha: 1)
        case .cabinet: material.diffuse.contents = rgb(0.50, 0.46, 0.41)
        case .black: material.diffuse.contents = UIColor(white: 0.14, alpha: 1)
        case .plant: material.diffuse.contents = rgb(0.30, 0.55, 0.28)
        case .pot: material.diffuse.contents = rgb(0.75, 0.72, 0.68)
        case .wood, .tile, .stone, .lawn, .terrace, .paving: material.diffuse.contents = UIColor.gray
        }
        materials[key] = material
        return material
    }
}

/// Gezeichnete Bodenmuster (Dielen, Fliesen, Rasen …), einmal erzeugt und dann wiederverwendet.
@MainActor
private enum PlanTextures {
    struct Pattern {
        var image: UIImage
        /// Kantenlänge, die das Bild in der Wirklichkeit bedeckt.
        var meters: CGFloat
    }

    private static var cache: [String: Pattern] = [:]

    static func pattern(for kind: PlanMaterial3D) -> Pattern? {
        let key = String(describing: kind)
        if let cached = cache[key] { return cached }
        let pattern: Pattern
        switch kind {
        case .wood: pattern = Pattern(image: planks(base: (0.77, 0.64, 0.48), rows: 12, variation: 0.03), meters: 1.5)
        case .terrace: pattern = Pattern(image: planks(base: (0.62, 0.48, 0.36), rows: 12, variation: 0.03), meters: 1.5)
        case .tile: pattern = Pattern(image: tiles(base: (0.90, 0.90, 0.88), grout: 0.74, count: 2, variation: 0.015), meters: 0.6)
        case .stone: pattern = Pattern(image: tiles(base: (0.63, 0.63, 0.62), grout: 0.52, count: 2, variation: 0.03), meters: 1.2)
        case .paving: pattern = Pattern(image: tiles(base: (0.70, 0.69, 0.67), grout: 0.58, count: 4, variation: 0.04), meters: 1.2)
        case .lawn: pattern = Pattern(image: speckles(base: (0.47, 0.60, 0.36)), meters: 3)
        default: return nil
        }
        cache[key] = pattern
        return pattern
    }

    /// Immer dieselbe Zufallsfolge, damit der Boden bei jedem Öffnen gleich aussieht.
    private struct Dice {
        var state: UInt64
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) % 10_000) / 10_000
        }
    }

    private static func render(_ size: CGFloat, _ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { draw($0.cgContext) }
    }

    private static func color(_ base: (CGFloat, CGFloat, CGFloat), _ shift: CGFloat) -> CGColor {
        UIColor(red: min(1, max(0, base.0 + shift)), green: min(1, max(0, base.1 + shift)), blue: min(1, max(0, base.2 + shift)), alpha: 1).cgColor
    }

    /// Dielen in Reihen, versetzt gestoßen, mit feiner Maserung.
    private static func planks(base: (CGFloat, CGFloat, CGFloat), rows: Int, variation: CGFloat) -> UIImage {
        let size: CGFloat = 512, rowHeight = size / CGFloat(rows)
        var dice = Dice(state: 7)
        return render(size) { ctx in
            for row in 0..<rows {
                let y = CGFloat(row) * rowHeight
                var x = -dice.next() * size * 0.5
                while x < size {
                    let length = size * (0.45 + dice.next() * 0.4)
                    let plank = CGRect(x: x, y: y, width: length, height: rowHeight)
                    ctx.setFillColor(color(base, (dice.next() - 0.5) * 2 * variation))
                    ctx.fill(plank)
                    ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.05).cgColor)
                    ctx.setLineWidth(1)
                    for _ in 0..<4 {
                        let gy = y + 4 + dice.next() * (rowHeight - 8)
                        ctx.move(to: CGPoint(x: x, y: gy))
                        ctx.addLine(to: CGPoint(x: x + length, y: gy + (dice.next() - 0.5) * 3))
                        ctx.strokePath()
                    }
                    ctx.setFillColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                    ctx.fill(CGRect(x: x + length - 1.5, y: y, width: 1.5, height: rowHeight))
                    x += length
                }
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                ctx.fill(CGRect(x: 0, y: y, width: size, height: 1.5))
            }
        }
    }

    private static func tiles(base: (CGFloat, CGFloat, CGFloat), grout: CGFloat, count: Int, variation: CGFloat) -> UIImage {
        let size: CGFloat = 256, tile = size / CGFloat(count), joint: CGFloat = 3
        var dice = Dice(state: 11)
        return render(size) { ctx in
            ctx.setFillColor(UIColor(white: grout, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            for i in 0..<count {
                for j in 0..<count {
                    ctx.setFillColor(color(base, (dice.next() - 0.5) * 2 * variation))
                    ctx.fill(CGRect(x: CGFloat(i) * tile + joint / 2, y: CGFloat(j) * tile + joint / 2, width: tile - joint, height: tile - joint))
                }
            }
        }
    }

    private static func speckles(base: (CGFloat, CGFloat, CGFloat)) -> UIImage {
        let size: CGFloat = 256
        var dice = Dice(state: 3)
        return render(size) { ctx in
            ctx.setFillColor(color(base, 0))
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            for _ in 0..<2600 {
                ctx.setFillColor(color(base, (dice.next() - 0.5) * 0.12))
                ctx.fill(CGRect(x: dice.next() * size, y: dice.next() * size, width: 2 + dice.next() * 3, height: 2 + dice.next() * 3))
            }
        }
    }
}

private struct FloorPlan3DCanvas: UIViewRepresentable {
    let stage: FloorPlan3DStage

    func makeUIView(context: Context) -> SCNView {
        let view = FittingSCNView()
        view.onLayout = { [weak stage] size in stage?.layout(size: size) }
        view.scene = stage.scene
        view.backgroundColor = UIColor(white: 0.97, alpha: 1)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        // Ohne laufendes Rendern bleibt das erste Bild auf manchen Geräten leer.
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 30
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.maximumVerticalAngle = 89
        view.defaultCameraController.minimumVerticalAngle = 8
        stage.view = view
        stage.setView(.angled, animated: false)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}

/// Meldet seine Größe, damit die Kamera das Haus passend ins Bild rückt.
private final class FittingSCNView: SCNView {
    var onLayout: ((CGSize) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(bounds.size)
    }
}
