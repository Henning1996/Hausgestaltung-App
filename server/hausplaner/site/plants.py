"""Pflanzenliste für das Münsterland (Raum Emsdetten): winterhart, für eher sandige Böden,
überwiegend heimisch. Die KI wählt nur aus dieser Liste – sie erfindet keine Pflanzen.

Die Liste ist eine Empfehlung für das Gespräch mit Gärtnerei oder Baumschule, keine Fachplanung.
`native` heißt: in Nordwestdeutschland heimische Wildart.
"""

from hausplaner.model.schema import ApiModel


class Plant(ApiModel):
    id: str
    name: str
    botanical: str
    # Hecke, Baum, Strauch, Staude, Gras, Bodendecker, Kletterpflanze, Obst
    type: str
    # Sonne, Halbschatten, Schatten (auch kombiniert)
    location: str
    height_m: str
    # gering, mittel, hoch
    care: str
    native: bool
    note: str = ""


def _p(id, name, botanical, type, location, height_m, care, native, note="") -> Plant:
    return Plant(id=id, name=name, botanical=botanical, type=type, location=location,
                 height_m=height_m, care=care, native=native, note=note)


PLANTS: list[Plant] = [
    # Hecken und Sichtschutz
    _p("hainbuche", "Hainbuche", "Carpinus betulus", "Hecke", "Sonne bis Schatten", "1,5–3", "mittel", True,
       "Klassische Schnitthecke, behält trockenes Laub im Winter – Sichtschutz fast ganzjährig."),
    _p("rotbuche", "Rotbuche", "Fagus sylvatica", "Hecke", "Sonne bis Halbschatten", "1,5–3", "mittel", True,
       "Schnitthecke mit Winterlaub; mag keine Staunässe."),
    _p("liguster", "Liguster", "Ligustrum vulgare", "Hecke", "Sonne bis Halbschatten", "1–2,5", "mittel", True,
       "Robust und schnittverträglich; Blüten für Insekten, Beeren giftig."),
    _p("eibe", "Eibe", "Taxus baccata", "Hecke", "Sonne bis Schatten", "1–2,5", "gering", True,
       "Immergrün und sehr schnittverträglich. Giftig – bei kleinen Kindern abwägen."),
    _p("feldahorn", "Feldahorn", "Acer campestre", "Hecke", "Sonne bis Halbschatten", "2–4", "mittel", True,
       "Als frei wachsende oder geschnittene Hecke; schöne gelbe Herbstfärbung."),
    _p("weissdorn", "Weißdorn", "Crataegus monogyna", "Hecke", "Sonne bis Halbschatten", "2–4", "gering", True,
       "Dornig, dicht, wertvoll für Vögel; gut für eine frei wachsende Wildhecke."),
    # Bäume
    _p("eberesche", "Eberesche (Vogelbeere)", "Sorbus aucuparia", "Baum", "Sonne bis Halbschatten", "6–10", "gering", True,
       "Kleiner Hausbaum für sandige Böden; Beeren für Vögel."),
    _p("felsenbirne", "Kupfer-Felsenbirne", "Amelanchier lamarckii", "Baum", "Sonne bis Halbschatten", "4–6", "gering", False,
       "Mehrstämmiger Kleinbaum: Blüte im April, essbare Früchte, leuchtende Herbstfärbung."),
    _p("zierapfel", "Zierapfel", "Malus (Zierformen)", "Baum", "Sonne", "4–6", "gering", False,
       "Kleiner Blütenbaum für den Vorgarten; Früchte bleiben lange hängen."),
    _p("apfel", "Apfelbaum (Halbstamm)", "Malus domestica", "Obst", "Sonne", "4–6", "mittel", False,
       "Schattenspender und Ernte; regionale Sorten bei der Baumschule erfragen."),
    _p("sandbirke", "Sandbirke", "Betula pendula", "Baum", "Sonne", "15–20", "gering", True,
       "Typisch für Sandböden, wird aber groß – nur mit viel Platz und Abstand zum Haus."),
    # Sträucher
    _p("hasel", "Haselnuss", "Corylus avellana", "Strauch", "Sonne bis Halbschatten", "4–6", "gering", True,
       "Großer Strauch für die Grundstücksecke; frühe Pollen für Bienen, Nüsse im Herbst."),
    _p("holunder", "Schwarzer Holunder", "Sambucus nigra", "Strauch", "Sonne bis Halbschatten", "4–6", "gering", True,
       "Blüten und Beeren verwertbar (Beeren nur gekocht)."),
    _p("hundsrose", "Hundsrose", "Rosa canina", "Strauch", "Sonne", "2–3", "gering", True,
       "Wildrose mit Hagebutten; braucht Platz, gut in der Wildhecke."),
    _p("schneeball", "Gewöhnlicher Schneeball", "Viburnum opulus", "Strauch", "Sonne bis Halbschatten", "2–4", "gering", True,
       "Weiße Blüte, rote Beeren; mag eher frischen Boden – auf Sand gut wässern und mulchen."),
    _p("kornelkirsche", "Kornelkirsche", "Cornus mas", "Strauch", "Sonne bis Halbschatten", "3–5", "gering", False,
       "Blüht schon im Februar/März gelb; sehr frühe Bienenweide, essbare Früchte."),
    _p("faulbaum", "Faulbaum", "Frangula alnus", "Strauch", "Sonne bis Halbschatten", "2–4", "gering", True,
       "Unauffällig, aber lange Blütezeit – sehr wertvoll für Insekten; für saure Sandböden."),
    _p("johannisbeere", "Johannisbeere", "Ribes rubrum", "Obst", "Sonne bis Halbschatten", "1–1,5", "mittel", False,
       "Beerenstrauch für das Nutzbeet oder als kleine Naschhecke."),
    _p("himbeere", "Himbeere", "Rubus idaeus", "Obst", "Sonne bis Halbschatten", "1,5–2", "mittel", True,
       "Am Spalier ziehen; mag humosen, leicht sauren Boden."),
    # Stauden
    _p("lavendel", "Lavendel", "Lavandula angustifolia", "Staude", "Sonne", "0,4–0,6", "gering", False,
       "Mag durchlässigen Sandboden und volle Sonne; gut an Terrasse und Pool."),
    _p("katzenminze", "Katzenminze", "Nepeta × faassenii", "Staude", "Sonne", "0,3–0,6", "gering", False,
       "Lange Blüte, trockenheitsverträglich, Bienenmagnet."),
    _p("storchschnabel", "Blut-Storchschnabel", "Geranium sanguineum", "Staude", "Sonne bis Halbschatten", "0,2–0,4", "gering", True,
       "Pflegeleichter Flächendecker für sonnige Beetränder."),
    _p("schafgarbe", "Schafgarbe", "Achillea millefolium", "Staude", "Sonne", "0,4–0,7", "gering", True,
       "Verträgt Trockenheit und magere Böden."),
    _p("wiesensalbei", "Wiesen-Salbei", "Salvia pratensis", "Staude", "Sonne", "0,4–0,6", "gering", True,
       "Blau-violette Blüte im Frühsommer; mag es eher trocken und mager."),
    _p("fetthenne", "Große Fetthenne", "Hylotelephium telephium", "Staude", "Sonne", "0,3–0,6", "gering", True,
       "Blüht spät im Jahr, speichert Wasser – ideal bei Sommertrockenheit."),
    _p("sonnenhut", "Purpur-Sonnenhut", "Echinacea purpurea", "Staude", "Sonne", "0,8–1", "mittel", False,
       "Auffällige Sommerblüte, Samenstände für Vögel stehen lassen."),
    _p("frauenmantel", "Frauenmantel", "Alchemilla mollis", "Staude", "Sonne bis Halbschatten", "0,3–0,5", "gering", False,
       "Robuster Lückenfüller; nach der Blüte zurückschneiden."),
    _p("besenheide", "Besenheide", "Calluna vulgaris", "Staude", "Sonne", "0,2–0,5", "gering", True,
       "Typisch für die sandigen, sauren Böden der Region; späte Bienenweide."),
    # Gräser
    _p("pfeifengras", "Pfeifengras", "Molinia caerulea", "Gras", "Sonne bis Halbschatten", "0,6–1,5", "gering", True,
       "Heimisches Gras mit goldgelber Herbstfärbung."),
    _p("rasenschmiele", "Rasen-Schmiele", "Deschampsia cespitosa", "Gras", "Sonne bis Halbschatten", "0,6–1", "gering", True,
       "Filigrane Blütenwolken; braucht etwas frischeren Boden."),
    _p("lampenputzergras", "Lampenputzergras", "Pennisetum alopecuroides", "Gras", "Sonne", "0,6–0,9", "gering", False,
       "Weiche Blütenähren, passt modern an Terrasse und Pool."),
    # Bodendecker und Kletterpflanzen
    _p("immergruen", "Kleines Immergrün", "Vinca minor", "Bodendecker", "Halbschatten bis Schatten", "0,1–0,2", "gering", False,
       "Immergrüner Teppich unter Gehölzen."),
    _p("waldsteinie", "Waldsteinie (Golderdbeere)", "Waldsteinia ternata", "Bodendecker", "Halbschatten bis Schatten", "0,1–0,15", "gering", False,
       "Dichter, pflegeleichter Bodendecker mit gelber Blüte."),
    _p("efeu", "Efeu", "Hedera helix", "Kletterpflanze", "Halbschatten bis Schatten", "bis 10", "gering", True,
       "Immergrün an Zaun oder Mauer; späte Blüte für Insekten. Nicht an empfindliche Fassaden."),
    _p("waldgeissblatt", "Wald-Geißblatt", "Lonicera periclymenum", "Kletterpflanze", "Halbschatten", "3–5", "gering", True,
       "Duftende Blüten am Rankgerüst oder Sichtschutzzaun."),
    _p("thymian", "Thymian", "Thymus vulgaris", "Staude", "Sonne", "0,1–0,3", "gering", False,
       "Küchenkraut für sandige, sonnige Stellen – auch als Beeteinfassung."),
]

BY_ID: dict[str, Plant] = {plant.id: plant for plant in PLANTS}
# Häufig angeboten, hier aber bewusst nicht empfohlen.
NOT_RECOMMENDED = "Kirschlorbeer, Schmetterlingsflieder und Bambus ohne Sperre sind bewusst nicht dabei (breiten sich aus oder bieten Tieren wenig)."
