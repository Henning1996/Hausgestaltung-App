"""Geometrie-Grundfunktionen der Planungs-Engine (reine Integer-Arithmetik, mm)."""

from hausplaner.model.schema import Rect


def overlap_area_mm2(a: Rect, b: Rect) -> int:
    """Überlappungsfläche in mm². Reine Kantenberührung ergibt 0."""
    width = min(a.right, b.right) - max(a.x_mm, b.x_mm)
    depth = min(a.bottom, b.bottom) - max(a.y_mm, b.y_mm)
    if width <= 0 or depth <= 0:
        return 0
    return width * depth


def contains(outer: Rect, inner: Rect) -> bool:
    """True, wenn inner vollständig in outer liegt; der Rand zählt als innen."""
    return (
        inner.x_mm >= outer.x_mm
        and inner.y_mm >= outer.y_mm
        and inner.right <= outer.right
        and inner.bottom <= outer.bottom
    )


def shared_wall_mm(a: Rect, b: Rect) -> int:
    """Länge der gemeinsamen Kante in mm, wenn sich die Rechtecke an einer Kante
    berühren. 0 bei Eckberührung, Abstand oder Überlappung."""
    depth_overlap = min(a.bottom, b.bottom) - max(a.y_mm, b.y_mm)
    width_overlap = min(a.right, b.right) - max(a.x_mm, b.x_mm)
    if depth_overlap > 0 and (a.right == b.x_mm or b.right == a.x_mm):
        return depth_overlap
    if width_overlap > 0 and (a.bottom == b.y_mm or b.bottom == a.y_mm):
        return width_overlap
    return 0
