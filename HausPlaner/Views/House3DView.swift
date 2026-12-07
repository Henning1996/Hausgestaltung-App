import SceneKit
import SwiftData
import SwiftUI

/// Der Entwurf in 3D: von außen drehen, Dach und Obergeschoss ausblenden, Dachform wählen, Sonnenstand ansehen.
struct House3DView: View {
    @Environment(\.modelContext) private var context
    let project: Project
    let variant: Variant

    @State private var stage = House3DStage()
    @State private var showRoof = true
    @State private var showUpper = true
    @State private var month = 6
    @State private var hour = 14.0

    private var sun: (elevation: Double, azimuth: Double) { SunPosition.at(month: month, hour: hour) }

    var body: some View {
        let model = variant.model3D(project: project)
        VStack(spacing: 0) {
            if model.storeys.isEmpty {
                ContentUnavailableView("Noch kein Haus", systemImage: "house", description: Text("Dieser Entwurf hat noch keine Räume."))
            } else {
                House3DCanvas(stage: stage)
                    .overlay(alignment: .topLeading) {
                        Text("Ziehen dreht, zwei Finger verschieben, Spreizen zoomt.")
                            .font(.caption).padding(6)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 6))
                            .padding(8)
                    }
                controls(model)
            }
        }
        .navigationTitle("3D-Ansicht")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { rebuild(model, resetCamera: true) }
        .onChange(of: variant.roofRaw) { _, _ in rebuild(variant.model3D(project: project), resetCamera: false) }
        .onChange(of: showRoof) { _, _ in applyVisibility() }
        .onChange(of: showUpper) { _, _ in applyVisibility() }
        .onChange(of: month) { _, _ in applySun() }
        .onChange(of: hour) { _, _ in applySun() }
    }

    private func controls(_ model: HouseModel3D) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Toggle(isOn: $showRoof) { Label("Dach", systemImage: "triangle") }
                    .disabled(!showUpper)
                if model.storeys.count > 1 {
                    Toggle(isOn: $showUpper) { Label("Obergeschoss", systemImage: "square.stack") }
                }
                Spacer()
                Button { stage.resetCamera() } label: { Label("Ansicht zurücksetzen", systemImage: "arrow.counterclockwise").labelStyle(.iconOnly) }
                    .buttonStyle(.bordered)
            }
            .toggleStyle(.button)
            Picker("Dachform", selection: Binding(get: { variant.roofShape }, set: { variant.roofShape = $0; try? context.save() })) {
                ForEach(RoofShape.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            if project.ruleFlatRoofRequired && variant.roofShape != .flat {
                Label("Laut euren Regeln ist ein Flachdach vorgeschrieben.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Label(House3DView.sunText(month: month, hour: hour, elevation: sun.elevation), systemImage: sun.elevation > 0 ? "sun.max" : "moon")
                        .font(.footnote)
                    Spacer()
                    Picker("Monat", selection: $month) {
                        ForEach(1...12, id: \.self) { Text(House3DView.monthNames[$0 - 1]).tag($0) }
                    }
                    .labelsHidden()
                }
                Slider(value: $hour, in: 5...22, step: 0.5) { Text("Uhrzeit") }
            }
            Text("Geändert wird im 2D-Bild; die 3D-Ansicht zeigt immer den aktuellen Stand. Höhen, Dachneigung und Fenstermaße sind Annahmen.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
    }

    static let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]

    static func sunText(month: Int, hour: Double, elevation: Double) -> String {
        let h = Int(hour), m = Int((hour - Double(h)) * 60)
        let time = String(format: "%d:%02d Uhr", h, m)
        return elevation > 0 ? "\(time) · Sonne \(Int(elevation.rounded()))° hoch" : "\(time) · Sonne ist unter"
    }

    private func rebuild(_ model: HouseModel3D, resetCamera: Bool) {
        stage.show(model, plot: CGSize(width: project.plotWidth, height: project.plotDepth), resetCamera: resetCamera)
        applyVisibility()
        applySun()
    }

    private func applyVisibility() {
        stage.setVisible(upper: showUpper, roof: showRoof && showUpper)
    }

    private func applySun() {
        let sun = sun
        stage.setSun(direction: SunPosition.direction(elevation: sun.elevation, azimuth: sun.azimuth, northDegrees: project.northDegrees),
                     elevation: sun.elevation)
    }
}

/// Die SceneKit-Szene mit ihren Gruppen; bleibt beim Umschalten erhalten, damit die Kamera stehen bleibt.
@MainActor
final class House3DStage {
    let scene = SCNScene()
    private let house = SCNNode()
    private var storeyNodes: [SCNNode] = []
    private let roofNode = SCNNode()
    private let siteNode = SCNNode()
    private let cameraNode = SCNNode()
    private let sunNode = SCNNode()
    private let ambientNode = SCNNode()
    private var home: (position: SCNVector3, target: SCNVector3) = (SCNVector3Zero, SCNVector3Zero)
    weak var view: SCNView?

    init() {
        scene.background.contents = UIColor(red: 0.80, green: 0.89, blue: 0.97, alpha: 1)
        scene.rootNode.addChildNode(house)
        house.addChildNode(roofNode)
        scene.rootNode.addChildNode(siteNode)
        let camera = SCNCamera()
        camera.zNear = 0.2
        camera.zFar = 400
        camera.fieldOfView = 50
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        let sun = SCNLight()
        sun.type = .directional
        sun.castsShadow = true
        sun.shadowMode = .forward
        sun.shadowColor = UIColor.black.withAlphaComponent(0.45)
        sun.shadowRadius = 2
        sun.shadowBias = 4
        sun.shadowSampleCount = 8
        sun.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.automaticallyAdjustsShadowProjection = true
        sunNode.light = sun
        scene.rootNode.addChildNode(sunNode)
        let ambient = SCNLight()
        ambient.type = .ambient
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)
    }

    func show(_ model: HouseModel3D, plot: CGSize, resetCamera: Bool) {
        storeyNodes.forEach { $0.removeFromParentNode() }
        storeyNodes = model.storeys.map { boxes in
            let node = Self.node(for: boxes)
            house.addChildNode(node)
            return node
        }
        roofNode.childNodes.forEach { $0.removeFromParentNode() }
        roofNode.addChildNode(Self.node(for: model.roof))
        if let surface = Self.mesh(model.roofTriangles, material: .roof) { roofNode.addChildNode(surface) }
        if let gables = Self.mesh(model.gableTriangles, material: .wall) { roofNode.addChildNode(gables) }
        siteNode.childNodes.forEach { $0.removeFromParentNode() }
        siteNode.addChildNode(Self.node(for: model.site))
        let centre = SCNVector3(Float(model.footprint.midX), Float(model.height / 2), Float(model.footprint.midY))
        let reach = Float(max(model.footprint.width, model.footprint.height, 8)) * 2.3
        home = (SCNVector3(centre.x + reach * 0.75, Float(model.height) + reach * 0.7, centre.z + reach), centre)
        if resetCamera { self.resetCamera() }
    }

    func resetCamera() {
        cameraNode.position = home.position
        cameraNode.look(at: home.target)
        view?.pointOfView = cameraNode
        view?.defaultCameraController.target = home.target
    }

    func setVisible(upper: Bool, roof: Bool) {
        for (index, node) in storeyNodes.enumerated() where index > 0 { node.isHidden = !upper }
        roofNode.isHidden = !roof
    }

    func setSun(direction: Vec3, elevation: Double) {
        let up = max(0, sin(elevation * .pi / 180))
        sunNode.light?.intensity = elevation > 0 ? 400 + 800 * up : 0
        sunNode.light?.color = UIColor(red: 1, green: 0.92 + 0.08 * up, blue: 0.8 + 0.2 * up, alpha: 1)
        ambientNode.light?.intensity = elevation > 0 ? 450 + 250 * up : 180
        scene.background.contents = elevation > 0
            ? UIColor(red: 0.80, green: 0.89, blue: 0.97, alpha: 1)
            : UIColor(red: 0.10, green: 0.13, blue: 0.22, alpha: 1)
        guard elevation > 0 else { return }
        let target = home.target
        sunNode.position = SCNVector3(target.x + Float(direction.x) * 60, target.y + Float(direction.y) * 60, target.z + Float(direction.z) * 60)
        sunNode.look(at: target)
    }

    // MARK: Geometrie

    private static func node(for boxes: [Box3D]) -> SCNNode {
        let group = SCNNode()
        for box in boxes {
            let w = box.max.x - box.min.x, h = box.max.y - box.min.y, l = box.max.z - box.min.z
            guard w > 0, h > 0, l > 0 else { continue }
            let geometry = SCNBox(width: w, height: h, length: l, chamferRadius: 0)
            geometry.firstMaterial = material(box.material)
            let node = SCNNode(geometry: geometry)
            node.position = SCNVector3(Float(box.min.x + w / 2), Float(box.min.y + h / 2), Float(box.min.z + l / 2))
            node.castsShadow = box.material != .glass
            group.addChildNode(node)
        }
        return group
    }

    /// Dreiecke als eigene Fläche; jede Ecke trägt die Flächennormale, damit Kanten scharf bleiben.
    private static func mesh(_ triangles: [Tri3D], material kind: Material3D) -> SCNNode? {
        guard !triangles.isEmpty else { return nil }
        var vertices: [SCNVector3] = [], normals: [SCNVector3] = []
        for t in triangles {
            let u = (t.b.x - t.a.x, t.b.y - t.a.y, t.b.z - t.a.z), v = (t.c.x - t.a.x, t.c.y - t.a.y, t.c.z - t.a.z)
            var n = (u.1 * v.2 - u.2 * v.1, u.2 * v.0 - u.0 * v.2, u.0 * v.1 - u.1 * v.0)
            let length = max((n.0 * n.0 + n.1 * n.1 + n.2 * n.2).squareRoot(), 1e-9)
            n = (n.0 / length, n.1 / length, n.2 / length)
            for p in [t.a, t.b, t.c] {
                vertices.append(SCNVector3(Float(p.x), Float(p.y), Float(p.z)))
                normals.append(SCNVector3(Float(n.0), Float(n.1), Float(n.2)))
            }
        }
        let indices = (0..<Int32(vertices.count)).map { $0 }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let copy = material(kind).copy() as! SCNMaterial
        copy.isDoubleSided = true
        geometry.firstMaterial = copy
        return SCNNode(geometry: geometry)
    }

    private static var materials: [String: SCNMaterial] = [:]

    private static func material(_ kind: Material3D) -> SCNMaterial {
        let key = String(describing: kind)
        if let cached = materials[key] { return cached }
        let material = SCNMaterial()
        material.lightingModel = .lambert
        switch kind {
        case .wall: material.diffuse.contents = UIColor(white: 0.95, alpha: 1)
        case .innerWall: material.diffuse.contents = UIColor(white: 0.88, alpha: 1)
        case .glass:
            material.diffuse.contents = UIColor(red: 0.55, green: 0.75, blue: 0.9, alpha: 0.45)
            material.isDoubleSided = true
        case .door: material.diffuse.contents = UIColor(red: 0.35, green: 0.25, blue: 0.2, alpha: 1)
        case .floor: material.diffuse.contents = UIColor(red: 0.82, green: 0.72, blue: 0.58, alpha: 1)
        case .slab: material.diffuse.contents = UIColor(white: 0.8, alpha: 1)
        case .roof: material.diffuse.contents = UIColor(red: 0.36, green: 0.22, blue: 0.2, alpha: 1)
        case .ground: material.diffuse.contents = UIColor(red: 0.62, green: 0.72, blue: 0.5, alpha: 1)
        case .lawn: material.diffuse.contents = UIColor(red: 0.42, green: 0.66, blue: 0.36, alpha: 1)
        case .terrace: material.diffuse.contents = UIColor(red: 0.72, green: 0.6, blue: 0.45, alpha: 1)
        case .paving: material.diffuse.contents = UIColor(white: 0.66, alpha: 1)
        case .bed: material.diffuse.contents = UIColor(red: 0.45, green: 0.33, blue: 0.24, alpha: 1)
        case .water: material.diffuse.contents = UIColor(red: 0.25, green: 0.6, blue: 0.85, alpha: 1)
        case .building: material.diffuse.contents = UIColor(white: 0.85, alpha: 1)
        case .post: material.diffuse.contents = UIColor(red: 0.4, green: 0.3, blue: 0.22, alpha: 1)
        case .carportRoof: material.diffuse.contents = UIColor(white: 0.45, alpha: 1)
        }
        materials[key] = material
        return material
    }
}

private struct House3DCanvas: UIViewRepresentable {
    let stage: House3DStage

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = stage.scene
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        // Ohne laufendes Rendern bleibt das erste Bild auf manchen Geräten leer.
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 30
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.maximumVerticalAngle = 88
        view.defaultCameraController.minimumVerticalAngle = 2
        stage.view = view
        stage.resetCamera()
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}
