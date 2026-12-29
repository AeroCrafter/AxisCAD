"""Optional, user-invoked SOLIDWORKS Basic mate construction.

The export itself is offline. No auto-run, save, open, shell or external I/O
is emitted. Resolve *all* component faces before placing the first mate.
Only validated numbers and generated component IDs enter the source code.
"""

import math

PRELUDE = """' AxisCAD - optional SOLIDWORKS mate reconstruction for an open exported assembly
' Inspect this file and run only on a disposable copy with all components resolved.
' This macro never saves the document. If it stops, discard changes to the copy.
Option Explicit

Private Function AxisMatch(ByVal face As Object, ByVal target As Variant) As Boolean
    Dim surf As Object, v As Variant
    Dim ax As Double, ay As Double, az As Double
    Dim dx As Double, dy As Double, dz As Double, p As Double, r As Double
    Set surf = face.GetSurface
    If surf Is Nothing Then Exit Function
    If Abs(face.GetArea - target(7)) > 0.0000000001 + target(7) * 0.000001 Then Exit Function
    r = target(6)
    If r > 0 Then
        If Not surf.IsCylinder Then Exit Function
        v = surf.CylinderParams
        If Abs(v(6) - r) > 0.0000001 Then Exit Function
        ax = v(3)
        ay = v(4)
        az = v(5)
        dx = v(0) - target(0)
        dy = v(1) - target(1)
        dz = v(2) - target(2)
    Else
        If Not surf.IsPlane Then Exit Function
        v = surf.PlaneParams
        ax = v(0)
        ay = v(1)
        az = v(2)
        dx = v(3) - target(0)
        dy = v(4) - target(1)
        dz = v(5) - target(2)
    End If
    p = ax * target(3) + ay * target(4) + az * target(5)
    If Abs(Abs(p) - 1) > 0.0000001 Then Exit Function
    p = dx * ax + dy * ay + dz * az
    If r > 0 Then
        AxisMatch = (Abs(dx - p * ax) + Abs(dy - p * ay) + Abs(dz - p * az) < 0.0000001)
    Else
        AxisMatch = (Abs(p) < 0.0000001)
    End If
End Function

Private Function AxisFind(ByVal model As Object, ByVal label As String, ByVal target As Variant) As Object
    Dim comp As Object, part As Object, bodies As Variant, body As Object
    Dim face As Object, hit As Object, n As Long
    Set comp = model.GetComponentByName(label & "-1")
    If comp Is Nothing Then Err.Raise 513, , "Missing component " & label
    Set part = comp.GetModelDoc2
    If part Is Nothing Then Err.Raise 513, , "Resolve component " & label
    If LCase(Right(part.GetPathName, Len(label) + 7)) <> LCase(label & ".SLDPRT") Then Err.Raise 513, , "Unexpected part " & label
    bodies = part.GetBodies2(0, False)
    If Not IsArray(bodies) Then Err.Raise 513, , "No solid in " & label
    If UBound(bodies) <> LBound(bodies) Then Err.Raise 513, , "Multiple bodies in " & label
    Set body = bodies(LBound(bodies))
    Set face = body.GetFirstFace
    Do While Not face Is Nothing
        If AxisMatch(face, target) Then
            Set hit = face
            n = n + 1
        End If
        Set face = face.GetNextFace
    Loop
    If n <> 1 Then Err.Raise 513, , "Missing or ambiguous face in " & label
    Set AxisFind = comp.GetCorresponding(hit)
End Function

Sub main()
    Dim app As Object, model As Object, sel As Object, data As Object
    Dim feature As Object, result As Long, i As Long
    Dim kind As Variant, gap As Variant, theta As Variant
    On Error GoTo Failed
    Set app = Application.SldWorks
    Set model = app.ActiveDoc
    If model Is Nothing Then Err.Raise 513, , "Open the exported assembly first."
    If model.GetType <> 2 Then Err.Raise 513, , "An assembly must be active."
"""

END = """
    If MsgBox("Add these mates to the active copy? No file will be saved.", vbOKCancel + vbQuestion, "AxisCAD") <> vbOK Then Exit Sub
    Set sel = model.SelectionManager
    Set data = sel.CreateSelectData
    data.Mark = 1
    For i = 0 To UBound(kind)
        model.ClearSelection2 True
        If Not a(i).Select4(False, data) Then Err.Raise 513, , "First selection failed."
        If Not b(i).Select4(True, data) Then Err.Raise 513, , "Second selection failed."
        result = 0
        Set feature = model.AddMate5(kind(i), 2, False, gap(i), gap(i), gap(i), 0#, 0#, theta(i), theta(i), theta(i), False, False, 0, result)
        If feature Is Nothing Or result <> 1 Then Err.Raise 513, , "Mate " & CStr(i + 1) & " returned " & CStr(result)
    Next i
    model.ClearSelection2 True
    If Not model.EditRebuild3 Then Err.Raise 513, , "Review the rebuild errors."
    MsgBox "Rebuilt. Check the mates and dimensions before saving a copy.", vbInformation, "AxisCAD"
    Exit Sub
Failed:
    MsgBox Err.Description & vbCrLf & "No file was saved. Discard partial edits to the copy.", vbExclamation, "AxisCAD"
End Sub
"""


def number(v):
    if type(v) not in (int, float) or not math.isfinite(v) or abs(v) > 1.0e9:
        raise ValueError("配合几何无效。")
    # Use a plain decimal literal to avoid locale-specific formatting.
    return (format(v, ".15f").rstrip("0").rstrip(".") or "0") + "#"


def generate(links, parts):
    if not 1 <= len(links) <= 120:
        raise ValueError("配合宏要求 1 至 120 项有效配合。可取消宏选项单独保存装配体。")
    lines = [
        PRELUDE,
        f'    If model.GetComponentCount(True) <> {len(parts)} Then Err.Raise 513, , "Unexpected component count."',
        f"    Dim a({len(links) - 1}) As Object, b({len(links) - 1}) As Object",
        f"    ReDim kind({len(links) - 1}), gap({len(links) - 1}), theta({len(links) - 1})",
    ]
    for i, link in enumerate(links):
        kind = link["type"]
        if type(kind) != int or kind not in (0, 1, 2, 3, 5, 6):
            raise ValueError("此配合类型不能生成宏。")
        for side, variable in (("left", "a"), ("right", "b")):
            geom = link[side]
            k = geom["index"]
            if type(k) != int or not 0 <= k < len(parts):
                raise ValueError("配合的零件索引无效。")
            # nativeMateFace already subtracts the reference origin in OCCT.
            # AxisFind compares with part.GetBodies2, in part-local metres.
            values = geom["point"] + geom["axis"] + [geom["radius"], geom["area"]]
            if len(values) != 8:
                raise ValueError("选面数据不完整。")
            label = f"P{k + 1:05d}"
            args = ", ".join(map(number, values))
            lines.append(f'    Set {variable}({i}) = AxisFind(model, "{label}", Array({args}))')
            lines.append(f'    If {variable}({i}) Is Nothing Then Err.Raise 513, , "Cannot resolve {label}"')
        lines.extend(
            [
                f"    kind({i}) = {kind}",
                f"    gap({i}) = {number(link['distance'])}",
                f"    theta({i}) = {number(link['angle'])}",
            ]
        )
    lines.append(END)
    return "\n".join(lines).replace("\n", "\r\n").encode("ascii")
