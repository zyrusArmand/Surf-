// Models by name. The .glb files under Assets/Resources/Models are imported by glTFast into
// prefabs, so Resources.Load hands back the finished object. Anything missing falls back to a
// primitive of about the right size, so the game always runs -- the same rule the web version
// has: a file that is not there keeps the built-in shape.
using UnityEngine;

public static class Models
{
    public static GameObject Spawn(string name, Transform parent, float targetHeight, PrimitiveType fallback = PrimitiveType.Capsule)
    {
        var prefab = Resources.Load<GameObject>("Models/" + name);
        GameObject go;
        if (prefab != null)
        {
            go = Object.Instantiate(prefab, parent);
            go.name = name;
            Repair(go);
            Fit(go, targetHeight);
        }
        else
        {
            go = GameObject.CreatePrimitive(fallback);
            go.name = name + " (stand-in)";
            go.transform.SetParent(parent, false);
            go.transform.localScale = Vector3.one * targetHeight;
            var col = go.GetComponent<Collider>(); if (col) Object.Destroy(col);
        }
        return go;
    }

    /// A rider's fur, lit as the web lights it (web 21604-21619): the character files come with their
    /// colour texture wired into the EMISSIVE slot at full strength as well, so the animal glows by
    /// itself -- flat, and bright enough past white that the bloom smears a haze round him, which
    /// reads as a blurry rider. The web switches that glow off and makes the fur matt (roughness at
    /// least 0.88, no metal); this keeps a little of it (RiderFill) in place of the web's rim light.
    /// The texture itself is left exactly as it is. Works on the copies each renderer gets, so the
    /// model file's own materials are never touched.
    /// how much of his own colour he keeps as glow: none left him too dark against the sun (the web
    /// lifts his shadow side with a rim light and a stronger fill, which this stands in for); all of
    /// it was the blurry haze. Enough to lift the shade, nowhere near enough to bloom.
    public const float RiderFill = 0.12f;        // a whisper of it: the key light (Bootstrap) does the lifting; 0.3 flattened and faded him

    public static void Matte(GameObject go)
    {
        if (go == null) return;
        foreach (var r in go.GetComponentsInChildren<Renderer>(true))
        {
            if (r is ParticleSystemRenderer) continue;
            var mats = r.materials;                                  // this renderer's own copies
            foreach (var m in mats)
            {
                if (m == null) continue;
                // the glow kept only as a soft fill: its own texture at RiderFill, or nothing if it had none
                bool glowTex = false;
                foreach (var k in new[] { "emissiveTexture", "_EmissionMap" }) if (m.HasProperty(k) && m.GetTexture(k) != null) glowTex = true;
                var fill = glowTex ? new Color(RiderFill, RiderFill, RiderFill, 1f) : Color.black;
                foreach (var k in new[] { "emissiveFactor", "_EmissionColor" }) if (m.HasProperty(k)) m.SetColor(k, fill);
                if (!glowTex) { m.DisableKeyword("_EMISSION"); m.globalIlluminationFlags = MaterialGlobalIlluminationFlags.EmissiveIsBlack; }
                if (m.HasProperty("roughnessFactor")) m.SetFloat("roughnessFactor", Mathf.Max(m.GetFloat("roughnessFactor"), 0.88f));
                foreach (var k in new[] { "_Smoothness", "_Glossiness" }) if (m.HasProperty(k)) m.SetFloat(k, Mathf.Min(m.GetFloat(k), 0.12f));
                foreach (var k in new[] { "metallicFactor", "_Metallic" }) if (m.HasProperty(k)) m.SetFloat(k, 0f);
            }
            r.materials = mats;
        }
    }

    /// Stand a rider square across his board, as the web does (web 21480-21513): where his face
    /// points is read off his own head and muzzle bones, and he is turned so it points across the
    /// board toward the right of the frame, exactly side-on (the web's 93 degree stance, less its
    /// three degrees toward the lens, as asked). The fixed turn he is set to on the board alone left him facing round into
    /// the lens, three-quarters on. Call before the rig takes his rest pose.
    public static void FaceAcross(Transform who)
    {
        if (who == null) return;
        Transform h = null, f = null;
        var all = who.GetComponentsInChildren<Transform>(true);
        foreach (var t in all) if (t.name.ToLowerInvariant() == "head") { h = t; break; }
        foreach (var name in new[] { "headfront", "headend", "head_end", "headtip", "muzzle", "nose", "snout", "jaw" })
        {
            foreach (var t in all) if (t.name.ToLowerInvariant() == name) { f = t; break; }
            if (f != null) break;
        }
        if (h == null || f == null) return;
        var d = f.position - h.position; d.y = 0f;
        if (d.sqrMagnitude < 1e-8f) return;
        // the BODY's facing, not the head's (a head turned in the rest pose turns him with it): square
        // to the line across his hips, or his shoulders, on whichever side his face is
        Transform la = null, ra = null;
        foreach (var pair in new[] { new[] { "leftupleg", "rightupleg" }, new[] { "leftarm", "rightarm" } })
        {
            la = null; ra = null;
            foreach (var t in all) { var n = t.name.ToLowerInvariant(); if (n == pair[0]) la = t; else if (n == pair[1]) ra = t; }
            if (la != null && ra != null) break;
        }
        if (la != null && ra != null)
        {
            var across = ra.position - la.position; across.y = 0f;
            if (across.sqrMagnitude > 1e-6f)
            {
                var body = Vector3.Cross(across, Vector3.up).normalized;
                if (Vector3.Dot(body, d) < 0f) body = -body;
                d = body;
            }
        }
        // the web's facing, +x and a touch toward the lens, in this port's frame: the ride camera
        // looks down -z, so the right of the frame is -x here and the lens is toward +z
        var parent = who.parent;
        var want = new Vector3(-1f, 0f, 0f);                 // exactly side-on: as much of his front shows as his back
        if (parent != null) want = parent.TransformDirection(want);
        want.y = 0f;
        who.Rotate(0f, Vector3.SignedAngle(d, want, Vector3.up), 0f, Space.World);
    }

    /// Where on his board he stands, as the web has him (measured in a browser while riding): the
    /// middle of his body 0.85 ft behind the rig's origin, toward the tail and the camera, over the
    /// pad. The fixed seat put him nearer the middle of the board, so with the same camera more of
    /// the board showed in front of the lens and it read as a much longer board.
    public const float WebStandZ = 0.85f;
    public static void StandLikeWeb(Transform who)
    {
        if (who == null || who.parent == null) return;
        bool any = false; Bounds b = default;
        foreach (var r in who.GetComponentsInChildren<Renderer>(true))
        {
            if (r is ParticleSystemRenderer) continue;
            if (!any) { b = r.bounds; any = true; } else b.Encapsulate(r.bounds);
        }
        if (!any) return;
        float cz = who.parent.InverseTransformPoint(b.center).z;
        who.localPosition += new Vector3(0f, 0f, Mathf.Clamp(WebStandZ - cz, -1.5f, 1.5f));
    }

    /// the contour pass (Surf/RiderEdge) added over every one of his renderers: limbs read as shapes
    static Material edgeMat;
    public static void Edges(GameObject go)
    {
        if (go == null) return;
        if (edgeMat == null)
        {
            var keep = Resources.Load<Material>("ShaderKeep/Surf_RiderEdge");
            var sh = keep != null ? keep.shader : Shader.Find("Surf/RiderEdge");
            if (sh == null || !sh.isSupported) return;
            edgeMat = new Material(sh) { name = "rider edge" };
        }
        foreach (var r in go.GetComponentsInChildren<Renderer>(true))
        {
            if (r is ParticleSystemRenderer) continue;
            var mats = r.sharedMaterials;
            bool has = false; foreach (var m in mats) if (m == edgeMat) has = true;
            if (has) continue;
            var more = new Material[mats.Length + 1];
            System.Array.Copy(mats, more, mats.Length); more[mats.Length] = edgeMat;
            r.sharedMaterials = more;
        }
    }

    /// A material whose shader does not run on this pipeline draws bright pink. That happens when
    /// a model was imported before the project switched to URP. Swap any such material for a URP
    /// Lit one carrying the same colour and texture, so the model shows up either way.
    public static void Repair(GameObject go)
    {
        var lit = Shader.Find("Universal Render Pipeline/Lit");
        if (lit == null) return;
        foreach (var r in go.GetComponentsInChildren<Renderer>(true))
        {
            var mats = r.sharedMaterials; bool changed = false;
            for (int i = 0; i < mats.Length; i++)
            {
                var m = mats[i];
                if (m != null && m.shader != null && m.shader.isSupported && !m.shader.name.Contains("InternalError")) continue;
                var n = new Material(lit);
                if (m != null)
                {
                    Texture tex = null; Color col = Color.white;
                    foreach (var key in new[] { "baseColorTexture", "_BaseMap", "_MainTex" })
                        if (m.HasProperty(key) && m.GetTexture(key) != null) { tex = m.GetTexture(key); break; }
                    foreach (var key in new[] { "baseColorFactor", "_BaseColor", "_Color" })
                        if (m.HasProperty(key)) { col = m.GetColor(key); break; }
                    if (tex != null) n.SetTexture("_BaseMap", tex);
                    n.SetColor("_BaseColor", col);
                    n.name = m.name + " (repaired)";
                }
                mats[i] = n; changed = true;
            }
            if (changed) r.sharedMaterials = mats;
        }
    }

    /// scale so the object stands targetHeight tall, and sit it on its own feet at y=0
    public static void Fit(GameObject go, float targetHeight)
    {
        var b = Bounds(go);
        if (b.size.y < 1e-4f) return;
        float s = targetHeight / b.size.y;
        go.transform.localScale = go.transform.localScale * s;
        b = Bounds(go);
        go.transform.localPosition -= new Vector3(b.center.x, b.min.y, b.center.z) - go.transform.localPosition;
    }

    /// scale so the object's longest side is targetLength (for boards and logs)
    public static void FitLength(GameObject go, float targetLength)
    {
        var b = Bounds(go);
        float longest = Mathf.Max(b.size.x, b.size.y, b.size.z);
        if (longest < 1e-4f) return;
        go.transform.localScale = go.transform.localScale * (targetLength / longest);
        // lay the LONGEST side along z, which is the way everything here travels, and then the
        // THINNEST side along y so the deck faces up. Each turn is applied in the parent's frame
        // (rotation on the left) so it moves world axes, whatever the model's own axes are.
        b = Bounds(go);
        if (b.size.x >= b.size.y && b.size.x >= b.size.z) go.transform.localRotation = Quaternion.Euler(0, 90, 0) * go.transform.localRotation;
        else if (b.size.y >= b.size.x && b.size.y >= b.size.z) go.transform.localRotation = Quaternion.Euler(90, 0, 0) * go.transform.localRotation;
        b = Bounds(go);
        if (b.size.x < b.size.y) go.transform.localRotation = Quaternion.Euler(0, 0, 90) * go.transform.localRotation;
        b = Bounds(go);
        go.transform.localPosition -= new Vector3(b.center.x, b.center.y, b.center.z) - go.transform.localPosition;
    }

    public static Bounds Bounds(GameObject go)
    {
        var rs = go.GetComponentsInChildren<Renderer>();
        if (rs.Length == 0) return new Bounds(go.transform.position, Vector3.zero);
        var b = rs[0].bounds;
        foreach (var r in rs) b.Encapsulate(r.bounds);
        // into the parent's local frame: the fits above work on local position and scale
        var p = go.transform.parent;
        if (p != null)
        {
            var c = p.InverseTransformPoint(b.center);
            var s = new Vector3(b.size.x / Mathf.Max(1e-4f, p.lossyScale.x), b.size.y / Mathf.Max(1e-4f, p.lossyScale.y), b.size.z / Mathf.Max(1e-4f, p.lossyScale.z));
            return new Bounds(c, s);
        }
        return b;
    }
}
