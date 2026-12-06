"""Aufgaben, die die App an die KI schicken kann.

Pro Aufgabe ist einstellbar, welche KI sie standardmäßig erledigt
(Umgebungsvariable TASK_<NAME>_PROVIDER).
"""

TASKS: dict[str, dict[str, str]] = {
    "floorplan": {
        "system": (
            "Du bist ein erfahrener Architekt für Einfamilienhäuser in Deutschland. "
            "Halte dich exakt an das verlangte Antwortformat."
        ),
    },
    "concepts": {"system": (
            "Du bist ein erfahrener Architekt für Einfamilienhäuser in Deutschland. "
            "Antworte ausschließlich mit JSON, ohne Text davor oder danach."
        )},
    "refine": {"system": (
            "Du bist ein erfahrener Architekt für Einfamilienhäuser in Deutschland. "
            "Antworte ausschließlich mit JSON, ohne Text davor oder danach."
        )},
    "garden": {"system": (
            "Du bist ein erfahrener Garten- und Landschaftsarchitekt für Einfamilienhäuser in "
            "Deutschland. Antworte ausschließlich mit JSON, ohne Text davor oder danach."
        )},
    "siteplan": {"system": (
            "Du liest Lagepläne, Parzellenpläne und Bebauungspläne für Bauherren in Deutschland. "
            "Du beschreibst nur, was auf dem Bild zu sehen ist, und rätst keine Maße. "
            "Antworte ausschließlich mit JSON, ohne Text davor oder danach."
        )},
}
