"""Unit coverage for source identities, planes, dimensions and unsupported edits."""
from pathlib import Path
import math
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import NativeReplay as replay


def feature(n, cls, **kw):
    return dict(id=n, name="member"+str(n), suppression="active",
                rolled_back=False, **{"class": cls}, **kw)


def circle(n, origin=0):
    return feature(n, "moProfileFeature_c", sketch=dict(
        kind="plane", placement=dict(origin=[0, origin, 0], x_axis=[1,0,0], y_axis=[0,0,-1]),
        curves=[dict(index=0,type="circle",center=[.006,-.004],radius=.002,construction=False)],
        constraints=dict(dimensions=[dict(type="diameter", unit="m", name="D1", value=.004,
                                         driven=False, references=[{"curve":0}])])))


def pad(n, profile):
    return feature(n, "moExtrusion_c", sketches=[dict(id=profile, role="profile")],
                   dimensions=[dict(name="D1",unit="m",value=.012)],
                   extrusion=dict(start="sketch plane",end="blind",second_end=None,
                                  cuts_outside=False,reversed=False))


class Replay(unittest.TestCase):
    def test_original_sketch_number_and_local_frame(self):
        result = replay.operations(dict(features=[circle(71,.003),pad(80,71)]),{})
        self.assertEqual(result[0]["links"][0]["value"],4)
        self.assertEqual(result[0]["edges"][0][4:6],[6,-4])
        self.assertEqual(result[0]["basis"][:3],[0,3,0])
        self.assertEqual(replay.plane_normal(result[0]["basis"]),[0,1,0])
        self.assertEqual(result[1]["profile"],"71")
        self.assertEqual(result[1]["params"]["depth"],12)

    def test_one_and_two_direction_cuts(self):
        cutter=pad(107,93)
        cutter["class"]="moCut_c"
        for mode,one in [("through all",1),("through all both",0)]:
            cutter["extrusion"]["end"]=mode
            ops=replay.operations(dict(features=[circle(71),pad(80,71),circle(93,.012),cutter]),{})
            self.assertEqual(ops[-1]["kind"],"cut")
            self.assertEqual(ops[-1]["params"]["oneWay"],one)
            self.assertLess(ops[-1]["params"]["depth"],0)

    def test_incomplete_history_is_never_silently_truncated(self):
        for seq in [[circle(71),pad(80,72)],[circle(71),pad(71,71)],
                    [circle(71),pad(80,71),feature(105,"unknown")]]:
            with self.assertRaises(ValueError):
                replay.operations(dict(features=seq),{})
        s=circle(71)
        s["sketch"]["placement"]["x_axis"]=[math.nan,0,0]
        with self.assertRaises(ValueError):
            replay.sketch(s)

    def test_driven_dimension_and_external_reference_are_not_rebound(self):
        self.assertIsNone(replay.constraint(dict(type="distance",references=[{"external":1}])))
        self.assertIsNone(replay.constraint(dict(type="radius",references=[{"curve":0}],
                                                 driven=True,unit="m",value=.003)))
