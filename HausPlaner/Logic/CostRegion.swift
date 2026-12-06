import Foundation

/// Richtwerte für die Baukosten je Kreis in NRW.
/// Quelle: NRW.BANK, „Baukosten – Öffentliche Wohnraumförderung 2025“: Bauwerkskosten
/// (Kostengruppen 300 + 400, also Rohbau, Ausbau und Haustechnik) in € je m² Wohn-/Nutzfläche,
/// kalkuliert in Förderanträgen für Mietwohnungsneubau. Für ein Einfamilienhaus nur ein Anhaltswert.
enum CostRegion {
    static let source = "NRW.BANK, Baukosten Öffentliche Wohnraumförderung 2025 (Bauwerkskosten je m²)"
    static let defaultName = "Kreis Steinfurt"

    static let all: [(name: String, bauwerk: Double)] = [
        ("Bielefeld", 3317), ("Bochum", 3248), ("Bonn", 3410), ("Dortmund", 3143), ("Düsseldorf", 3892),
        ("Ennepe-Ruhr-Kreis", 2671), ("Essen", 3031), ("Gelsenkirchen", 2939), ("Hagen", 2946), ("Hamm", 2664),
        ("Herne", 2915), ("Hochsauerlandkreis", 2755), ("Köln", 3106), ("Krefeld", 2861), ("Kreis Borken", 2782),
        ("Kreis Coesfeld", 2565), ("Kreis Düren", 2870), ("Kreis Euskirchen", 2838), ("Kreis Gütersloh", 2757),
        ("Kreis Heinsberg", 2881), ("Kreis Herford", 3055), ("Kreis Kleve", 2869), ("Kreis Lippe", 2743),
        ("Kreis Mettmann", 2998), ("Kreis Minden-Lübbecke", 2840), ("Kreis Olpe", 2796), ("Kreis Paderborn", 2843),
        ("Kreis Recklinghausen", 2751), ("Kreis Soest", 3541), ("Kreis Steinfurt", 2903), ("Kreis Unna", 3075),
        ("Kreis Viersen", 2956), ("Kreis Warendorf", 3201), ("Kreis Wesel", 2943), ("Leverkusen", 3296),
        ("Märkischer Kreis", 3209), ("Mönchengladbach", 2713), ("Münster", 3152), ("Oberbergischer Kreis", 2862),
        ("Oberhausen", 2797), ("Remscheid", 2884), ("Rhein Kreis Neuss", 3528), ("Rhein-Erft-Kreis", 3123),
        ("Rheinisch Bergischer Kreis", 3343), ("Rhein-Sieg-Kreis", 3469), ("Solingen", 2763),
        ("Städteregion Aachen", 2783), ("Wuppertal", 3022), ("NRW", 3000),
    ]

    static func bauwerkPerSquareMeter(for name: String) -> Double? {
        all.first { $0.name == name }?.bauwerk
    }
}
