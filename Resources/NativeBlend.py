"""Validate constant-radius rolling blends on their untrimmed supports."""

import math

from NativeDepth import check
from sld2step import Converter, Report, P, SCALE, shape_stats, ensure_solid, heal
from OCP.GeomAPI import GeomAPI_PointsToBSplineSurface
from OCP.GeomAbs import GeomAbs_C2
from OCP.TColgp import TColgp_Array2OfPnt
from OCP.gp import gp_Pnt


class Projected(Converter):
    samples = 61
    margin = 0.007
    tolerance = 1.0e-6

    def surface_blend(self, node):
        """Pass normal sections through contact points on the supporting surfaces.

        A nearby trimmed end is not a rolling contact after the centre of
        the fillet has travelled past it. Use the full support to extend
        each section slightly beyond its actual topological limits.
        """
        data = node.values
        guide = self.by[data["spine"]]
        if guide.name != "INTERSECTION":
            return super().surface_blend(node)
        path = self.curve(guide.index)
        support = []
        for ref in data["surface"]:
            side = self.by[ref]
            if side.name == "BLENDED_EDGE" and all(abs(r) < 1.0e-12 for r in side.values["range"]):
                support.append(("curve", self.curve(side.values["spine"])))
            else:
                support.append(("surf", self.surface(ref)[0]))

        def contact(center, index):
            return self._support_foot(center, support[index])

        chart = self.by[guide.values["chart"]].values
        u0 = self._project(path, P(chart["hvec"][:3]))[0]
        self._blend_eval[node.index] = dict(
            spine=path,
            spine_name=guide.name,
            t0=chart.get("base_parameter", 0.0),
            u0=u0,
            contact=contact,
            flip_v=not self.curve_sense(guide.index),
        )
        n, m = self.samples, 13
        grid = TColgp_Array2OfPnt(1, n, 1, m)
        samples = []
        for f in self.faces_of_surface(node.index):
            for loop in self.chain(self.by[f].values["loop"], "next"):
                for step in self.chain(self.by[loop].values["halfedge"], "forward"):
                    v = self.by[step].values["vertex"]
                    if v:
                        sample = P(self.by[self.by[v].values["point"]].values["pvec"])
                        samples.append(self._project(path, sample)[0])
        r = max(map(abs, data["range"])) * SCALE
        check(len(samples) >= 2 and max(samples) > min(samples), "too few end points")
        margin = self.margin * max(r, max(samples) - min(samples))
        lo = max(min(samples) - margin, path.FirstParameter())
        hi = min(max(samples) + margin, path.LastParameter())
        for i in range(n):
            origin = path.Value(lo + (hi - lo) * i / (n - 1))
            center = origin.Coord()
            a, b = ([p - q for p, q in zip(contact(origin, j).Coord(), center)] for j in (0, 1))
            ra, rb = math.hypot(*a), math.hypot(*b)
            angle = math.acos(max(-1.0, min(1.0, sum(x * y for x, y in zip(a, b)) / (ra * rb))))
            check(angle < math.pi - 1.0e-7, "degenerate half turn")
            for j in range(m):
                f = j / (m - 1)
                sa = (1.0 - f) if angle < 1.0e-7 else math.sin((1 - f) * angle) / math.sin(angle)
                sb = f if angle < 1.0e-7 else math.sin(f * angle) / math.sin(angle)
                grid.SetValue(
                    i + 1, j + 1, gp_Pnt(*(c + x * sa + y * sb * ra / rb for c, x, y in zip(center, a, b)))
                )
        fit = GeomAPI_PointsToBSplineSurface(grid, 3, 8, GeomAbs_C2, self.tolerance)
        check(fit.IsDone(), "failed fit")
        return fit.Surface()


def checked(nodes):
    engine = Projected(nodes, Report("local"))
    (ident,) = [q.index for q in nodes if q.name == "BODY"]
    shape, info = engine.body(ident)
    check(not info["face_errors"], str(info["face_errors"][:2]))
    solid = ensure_solid(heal(shape))
    return solid, shape_stats(solid)


def properties(data):
    """An independent in-memory check only. Never persist fitted surfaces."""
    from NativeGeometry import parse, transmit
    from OCP.BRepGProp import BRepGProp
    from OCP.GProp import GProp_GProps

    nodes = parse(transmit(data, 0))
    check(any(q.name == "BLENDED_EDGE" for q in nodes))
    shape, report = checked(nodes)
    check(
        report["valid"] and report["solids"] == 1 and report["faces"] == sum(q.name == "FACE" for q in nodes),
        "过渡面不能构成有效的封闭实体。",
    )
    vol = GProp_GProps()
    area = GProp_GProps()
    check(0 <= BRepGProp.VolumeProperties_s(shape, vol, 1.0e-10, True, False) < 1.0e-8)
    check(0 <= BRepGProp.SurfaceProperties_s(shape, area, 1.0e-10, False) < 1.0e-8)
    report.update(volume_mm3=vol.Mass(), area_mm2=area.Mass())
    return report, vol
