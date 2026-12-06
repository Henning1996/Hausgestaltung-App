import UIKit
import SwiftData
import SwiftUI

/// Editor für eine Variante: Grundstück, Außenflächen und Räume in 2D.
struct VariantEditorView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @Bindable var variant: Variant

    @State private var floor = 0
    @State private var pointsPerMeter: CGFloat = 24
    @State private var zoomBase: CGFloat = 24
    @State private var editingRoom: Room?
    @State private var editingArea: OutdoorArea?
    @State private var showAI = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView([.horizontal, .vertical]) {
                FloorPlanCanvas(
                    project: project,
                    variant: variant,
                    floor: floor,
                    pointsPerMeter: pointsPerMeter,
                    onSelectRoom: { editingRoom = $0 },
                    onSelectArea: { editingArea = $0 }
                )
                .padding(24)
            }
            .background(Color(.secondarySystemBackground))
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        pointsPerMeter = min(max(zoomBase * value.magnification, 6), 120)
                    }
                    .onEnded { _ in zoomBase = pointsPerMeter }
            )

            CostBar(project: project, variant: variant)
        }
        .navigationTitle(variant.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Geschoss", selection: $floor) {
                    Text("EG").tag(0)
                    Text("OG").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("KI-Entwurf", systemImage: "sparkles") { showAI = true }
                addMenu
                Button(variant.isFavorite ? "Favorit entfernen" : "Als Favorit markieren",
                       systemImage: variant.isFavorite ? "star.fill" : "star") {
                    variant.isFavorite.toggle()
                }
            }
        }
        .sheet(item: $editingRoom) { RoomInspector(room: $0) }
        .sheet(item: $editingArea) { OutdoorInspector(area: $0) }
        .sheet(isPresented: $showAI) {
            AIExchangeView(project: project, variant: variant)
        }
    }

    private var addMenu: some View {
        Menu {
            Section("Raum") {
                ForEach(RoomType.allCases) { type in
                    Button(type.label) { addRoom(type) }
                }
            }
            Section("Außenfläche") {
                ForEach(OutdoorKind.allCases) { kind in
                    Button(kind.label) { addArea(kind) }
                }
            }
        } label: {
            Label("Hinzufügen", systemImage: "plus")
        }
    }

    private func addRoom(_ type: RoomType) {
        let room = Room(name: type.label, type: type, x: project.plotWidth / 2 - 2, y: project.plotDepth / 2 - 2, width: 4, depth: 4, floor: floor)
        context.insert(room)
        variant.rooms?.append(room)
        editingRoom = room
    }

    private func addArea(_ kind: OutdoorKind) {
        let area = OutdoorArea(name: kind.label, kind: kind, x: 1, y: 1, width: 5, depth: 5)
        context.insert(area)
        variant.outdoorAreas?.append(area)
        editingArea = area
    }
}

/// Fußleiste mit Fläche und Kosten der Variante, live.
private struct CostBar: View {
    let project: Project
    let variant: Variant

    var body: some View {
        let costs = project.costs(for: variant)
        let state = CostCalculator.state(total: costs.total, budget: project.budgetTotal, bufferPercent: project.bufferPercent)
        HStack {
            VStack(alignment: .leading) {
                Text("Raumfläche \(PromptBuilder.format(costs.livingArea)) m²")
                Text("Versiegelt \(PromptBuilder.format(costs.sealedArea)) m²")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(PromptBuilder.formatEuro(costs.total))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(state.color)
                Text("von \(PromptBuilder.formatEuro(project.budgetTotal))")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
