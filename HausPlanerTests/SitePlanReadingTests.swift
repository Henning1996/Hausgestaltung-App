import SwiftData
import UIKit
import XCTest
@testable import HausPlaner

final class SitePlanReadingTests: XCTestCase {
    private let example = """
    {"found":true,"areaM2":476,"areaSource":"read","widthM":19.0,"depthM":25.0,"sizeSource":"estimated",
     "streetSide":"bottom","northDegrees":null,"note":"Grundstück 93.","provider":"claude-cli","model":"m",
     "usage":{"inputTokens":1,"outputTokens":2}}
    """

    /// Hält die Speicher am Leben, solange ein Test sein Projekt benutzt.
    private var contexts: [ModelContext] = []

    private func reading(_ json: String? = nil) throws -> SitePlanReading {
        try JSONDecoder().decode(SitePlanReading.self, from: Data((json ?? example).utf8))
    }

    private func makeProject() throws -> Project {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        let context = ModelContext(container)
        let project = Project(name: "P")
        context.insert(project)
        project.plotWidth = 20
        project.plotDepth = 30
        project.houseRect = CGRect(x: 9, y: 18, width: 10, height: 10)
        project.streetSide = .right
        project.northDegrees = 90
        project.drivewayOffset = 28
        contexts.append(context)
        return project
    }

    func testDecodesServerAnswer() throws {
        let r = try reading()
        XCTAssertTrue(r.isUsable)
        XCTAssertEqual(r.widthM, 19)
        XCTAssertEqual(r.streetSide, "bottom")
        XCTAssertNil(r.northDegrees)
    }

    func testNotFoundIsNotUsable() throws {
        XCTAssertFalse(try reading(#"{"found":false,"note":"nichts"}"#).isUsable)
        XCTAssertFalse(try reading(#"{"found":true,"widthM":19}"#).isUsable)
    }

    func testRowsSayReadOrEstimated() throws {
        XCTAssertEqual(try reading().rows, [
            .init(title: "Fläche", value: "ca. 476 m²", remark: "abgelesen"),
            .init(title: "Breite", value: "19 m", remark: "geschätzt"),
            .init(title: "Tiefe", value: "25 m", remark: "geschätzt"),
            .init(title: "Straße", value: "unten", remark: "erkannt"),
            .init(title: "Norden", value: "nicht auf dem Plan", remark: "bitte unten einstellen"),
        ])
    }

    func testRowsForReadSizeUnknownStreetAndNorthArrow() throws {
        let rows = try reading(#"{"found":true,"areaM2":480.5,"areaSource":"estimated","widthM":18.4,"depthM":26.1,"sizeSource":"read","northDegrees":90}"#).rows
        XCTAssertEqual(rows[0], .init(title: "Fläche", value: "ca. 480,5 m²", remark: "geschätzt"))
        XCTAssertEqual(rows[1], .init(title: "Breite", value: "18,4 m", remark: "abgelesen"))
        XCTAssertEqual(rows[3], .init(title: "Straße", value: "nicht erkannt", remark: "bitte unten wählen"))
        XCTAssertEqual(rows[4], .init(title: "Norden", value: "rechts", remark: "abgelesen"))
    }

    func testApplyKeepsHouseAndDrivewayValid() throws {
        let project = try makeProject()
        try reading().apply(to: project)
        XCTAssertEqual(project.plotWidth, 19)
        XCTAssertEqual(project.plotDepth, 25)
        XCTAssertEqual(project.streetSide, .bottom)
        XCTAssertEqual(project.northDegrees, 90)
        XCTAssertEqual(project.houseRect, CGRect(x: 9, y: 15, width: 10, height: 10))
        XCTAssertTrue(SiteRules.drivewayRange(side: .bottom, plotWidth: 19, plotDepth: 25).contains(project.drivewayOffset))
    }

    func testApplySmallerThanHouse() throws {
        let project = try makeProject()
        try reading(#"{"found":true,"widthM":8,"depthM":8,"sizeSource":"read"}"#).apply(to: project)
        XCTAssertEqual(project.houseRect.origin, .zero)
        XCTAssertEqual(project.streetSide, .right)
    }

    func testApplyNorthOnlyWhenRead() throws {
        let project = try makeProject()
        try reading(#"{"found":true,"widthM":19,"depthM":25,"northDegrees":270}"#).apply(to: project)
        XCTAssertEqual(project.northDegrees, 270)
    }

    func testApplyIgnoresUnusableOrOddValues() throws {
        let project = try makeProject()
        try reading(#"{"found":false}"#).apply(to: project)
        try reading(#"{"found":true,"widthM":-3,"depthM":25}"#).apply(to: project)
        XCTAssertEqual(project.plotWidth, 20)
        try reading(#"{"found":true,"widthM":19,"depthM":25,"streetSide":"quer"}"#).apply(to: project)
        XCTAssertEqual(project.streetSide, .right)
        XCTAssertEqual(project.plotWidth, 19)
    }

    func testPreparedImageShrinksToJPEG() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
        }
        let data = try XCTUnwrap(SitePlanReading.preparedImage(try XCTUnwrap(big.pngData())))
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(max(image.size.width * image.scale, image.size.height * image.scale), 2000, accuracy: 1)
        XCTAssertNil(SitePlanReading.preparedImage(Data("kein bild".utf8)))
    }

    func testSmallImageIsNotEnlarged() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200), format: format).image { _ in }
        let data = try XCTUnwrap(SitePlanReading.preparedImage(try XCTUnwrap(small.pngData())))
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(image.size.width * image.scale, 300, accuracy: 1)
    }

    func testSitePlanRequest() throws {
        let info: [String: Any] = ["HausPlanerServerURL": "https://example.test", "HausPlanerAppToken": "t"]
        let client = AIServerClient(config: try XCTUnwrap(AIServerConfig(info: info)))
        let request = try client.makeSitePlanRequest(jpeg: Data([0xFF, 0xD8]), plotLabel: " 93 ")
        XCTAssertEqual(request.url?.path, "/v1/site/read")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertEqual(body, ["imageBase64": "/9g=", "mediaType": "image/jpeg", "plotLabel": "93"])
    }
}
