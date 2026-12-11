// The shot: 4.9 feet over the water and eleven back, following his x, pulling back a little
// with speed and lifting with air, widening and leaning in at speed. The web game's numbers.
//
// Under the water the same geometry is measured off HIM instead of off the surface (web
// 47009-47107): a mounted shot through the launch, 4.6 up and 6.4 back aiming 2.6 below him,
// settling over his first two seconds under to 3.2 up, 6.9 back and 1.85 below, chased at 13
// then 3 a second, following all of his x and locked to it once it has caught up, and the lens
// held 1.15 feet under the sea once he is below it. The aim swings into the dive shot over the
// first four tenths of the arc rather than cutting (web 46921-46928).
//
// Ashore (web 46862-46874, 46898, 47108-47117) the chase camera has to actually chase: the
// ride's own geometry, 4.9 up and 11 back, measured off the SAND he is standing on and off HIM
// rather than the origin, all three axes eased at 3.4 a second, and the aim on him too (1.05 up
// off the sand, 14 past him). The fork's turn is applied last, to the shot (web 47123-47137):
// the eye and what it looks at are swung about the rider by forkYaw, so the camera keeps its
// distance and height and only its bearing changes. The chute tips the lens down the fall line
// (web 47188-47192): 5 up, 1.2 closer, 0.22 rad of pitch, all weighted by fallW.
using UnityEngine;

public class ChaseCamera : MonoBehaviour
{
    public BoardController rider;
    public Camera cam;
    public Dive dive;            // optional: the dive camera when he goes under
    public Island island;        // optional: the island's shot once he is ashore, and the fork's turn
    public Chute chute;          // optional: the lens tips down the fall line
    public float swCam;          // 0..1 while the set wave stands: lower, further back, aimed down the line
    public bool hold;            // the ring has the rider: the shot stops following and holds where it was
    public float glide;          // 1 under the paraglide (web glCam): the eye climbs with him one for one, sits 16 ft further back, and aims past him at the wing
    float camX, camY = 4.9f, camZ = 11f, lookX, camSpd;
    bool held; Vector3 heldPos, heldAim;
    const float FovFast = 7.5f;
    // the riding shot, as the web has it (eye 4.9 above the water and 11 behind, a 62 degree lens),
    // open in the Inspector so it can be dialled in live: select Camera in the Hierarchy while playing
    [Header("Riding shot (live-tunable)")]
    [Range(5f, 18f)] public float back = 11.0f;    // feet behind the rider
    [Range(1.5f, 9f)] public float up = 4.9f;      // feet above the water
    [Range(40f, 80f)] public float fov = 62f;      // the lens at rest, degrees (it widens with speed)
    // Match the web's framing of the rider, measured off the web game in a browser while riding: his
    // body 2.12 ft tall, its middle 0.95 ft above the rig and 0.85 ft behind it, the rig 0.34 ft above
    // the water, and the eye 10.15 ft behind and 3.61 ft above that middle. Unity's rider is sized and
    // placed a little differently, so the same eye numbers framed him smaller and further off; this
    // measures him once he is riding and puts the eye where his body sits in the frame as it does in
    // the web's -- the same size, at the same place on the screen, the same 8.75 degrees down.
    public bool matchWeb = true;
    // and then a little nearer and lower than the web, as asked: the eye's distance from him and its
    // height above him as shares of the web's (1 = exactly the web's framing)
    [Range(0.5f, 1.2f)] public float closer = 1f;     // 1 = the web's framing exactly
    [Range(0.5f, 1.2f)] public float lower = 1f;
    // In a carve the board yaws and rolls, and with the eye this close its tail swings right across
    // the lens and he turns round to face it. So the eye eases back and up with the carve, by these
    // many feet at a full one, and comes back in as he straightens out.
    [Range(0f, 5f)] public float carveBack = 0f;     // the web has none: off, so the shot is the web's
    [Range(0f, 2f)] public float carveUp = 0f;
    float carveEase;
    const float WebH = 2.12f, WebDz = 10.15f, WebDy = 3.61f, AimDrop = 3.85f;
    Transform fitRig, fitPug; bool fitted; float fitT;

    /// the rider has been (re)built: measure him again once he is riding
    public void Refit(Transform pug, Transform rig) { fitPug = pug; fitRig = rig; fitted = false; fitT = 0f; }

    void Fit()
    {
        fitted = true;
        if (!matchWeb || fitPug == null || fitRig == null) return;
        bool any = false; Bounds b = default;
        foreach (var rr in fitPug.GetComponentsInChildren<Renderer>())
        {
            if (!rr.enabled || rr is ParticleSystemRenderer) continue;
            if (!any) { b = rr.bounds; any = true; } else b.Encapsulate(rr.bounds);
        }
        if (!any || b.size.y < 0.3f) return;
        float s = Mathf.Clamp(b.size.y / WebH, 0.6f, 1.6f);            // his size against the web's
        float cz = b.center.z - fitRig.position.z;                      // his middle behind the rig (toward the camera is +z)
        float cy = b.center.y - fitRig.position.y;                      // and above it
        float rigUp = Mathf.Clamp(fitRig.position.y - rider.waterY, -0.5f, 1.5f);
        back = Mathf.Clamp(cz + s * WebDz * closer, 5f, 18f);
        up = Mathf.Clamp(rigUp + cy + s * WebDy * lower, 1.5f, 9f);
    }

    // ---- the dive's own three numbers (web _dvCam/_dvX/_dvY/_dvZ) ----
    const float DiveCamUp = 4.6f, DiveCamBack = 6.4f, DiveAimUp = -2.6f, DiveAimAhead = 6.0f;
    const float SwimCamUp = 3.2f, SwimCamBack = 6.9f, SwimAimUp = -1.85f;
    const float DiveCamK = 13.0f, SwimCamK = 3.0f, DiveCamDip = 1.15f;
    int dvCam; float dvX, dvY, dvZ;

    // ---- the island's (web ISLE_CAM_*) and the chute's (web FALL_CAM) ----
    const float IsleCamBack = 11.0f, IsleCamUp = 4.9f, IsleAimUp = 1.05f, IsleAimAhead = 14.0f, IsleCamK = 3.4f;
    const float FallCamLift = 5.0f, FallCamBack = -1.2f, FallCamPitch = 0.22f;

    public void Snap()
    {
        camX = rider.px; lookX = rider.px; camY = rider.waterY + up; camZ = back; camSpd = 0; held = false; dvCam = 0;
    }

    public void Step(float dt)
    {
        var r = rider;
        if (hold)
        {
            // No barrel camera: the ride camera simply stops when the ring takes charge. Any
            // re-placement is a snap at the instant of takeover, which is what gets noticed.
            if (!held) { held = true; heldPos = transform.position; heldAim = new Vector3(lookX, r.waterY + 1.05f + swCam * 1.5f, -14f - swCam * 10f); }
            transform.position = heldPos; transform.LookAt(heldAim, Vector3.up);
            camX = heldPos.x; camY = heldPos.y; camZ = heldPos.z;
            return;
        }
        held = false;
        if (!fitted && r.running && !r.wipe && !r.airborne) { fitT += dt; if (fitT > 0.6f) Fit(); }
        bool under = dive != null && dive.On;
        bool diveShot = dive != null && (dive.On || dive.Launch > Dive.LaunchLoad);   // the handover is the moment he leaves, not the crouch
        bool isle = island != null && island.Ashore;
        float airH = Mathf.Max(0f, r.py - r.waterY);
        // a camera that follows and nothing else (web 46836): the eye locked on his line, the aim a
        // fixed offset from wherever the eye is, so easing the eye only ever translates the shot --
        // he does not slide about the frame and the sea does not swing or pitch under him
        camX = r.px;
        lookX = r.px;
        carveEase += (Mathf.Abs(r.carve) - carveEase) * Mathf.Min(1f, dt * 3f);
        float eyeUp = up + carveEase * carveUp - swCam * 2.15f + airH * (0.62f + 0.38f * glide);
        float aimUp = (up - AimDrop) + swCam * 1.5f + airH * (0.62f + 0.38f * glide) + glide * 7.5f;
        if (!isle)
        {
            // ...and it stands down entirely once he is ashore: one owner of the camera at a time (web 46862)
            // under the canopy the eye tracks his height one for one, or the wing renders off the top
            // of the frame for the whole flight; and it sits further back, the wing is seventeen
            // feet across (web 46831-46873)
            float wantY = r.waterY + eyeUp;
            camY += (wantY - camY) * Mathf.Min(1f, dt * (airH > 0.5f ? 4f : 2.5f));
            if (!under) camY = Mathf.Max(camY, r.waterY + 2.3f);     // a rising face cannot close over the lens; wrong for a dive (web 46870)
            camZ += ((back + carveEase * carveBack + swCam * 4.6f + r.eff * 0.05f + airH * 0.22f + r.pz * 0.42f + glide * 16f) - camZ) * Mathf.Min(1f, dt * 2.4f);
        }
        if (diveShot)
        {
            float se = dive.Shot();
            // tight while he is going in, relaxing to the swimming lag over the two seconds the shot settles over
            float kd = Mathf.Min(1f, dt * (under ? (DiveCamK + (SwimCamK - DiveCamK) * se) : SwimCamK));
            if (dvCam == 0) { dvCam = 1; dvX = camX; dvY = camY; dvZ = camZ; }   // seeded from wherever the surf camera had got to
            float cUp = DiveCamUp + (SwimCamUp - DiveCamUp) * se, cBack = DiveCamBack + (SwimCamBack - DiveCamBack) * se;
            float lw = dive.Launch > Dive.LaunchLoad ? Mathf.Min(1f, (dive.Launch - Dive.LaunchLoad) / 0.40f) : 0f;
            float ry = r.py;                                        // the lift is inside py in this port
            dvY += ((ry + cUp) - dvY) * kd; dvZ += ((r.pz + cBack) - dvZ) * kd;
            if (lw > 0f) { dvY += ((ry + cUp) - dvY) * lw; dvZ += ((r.pz + cBack) - dvZ) * lw; }   // through the launch it is assigned, swung into over 0.4 s
            // the lens follows him under once HE is under: the sea sampled where the camera is
            float cs = WaveField.Height(dvX, WaveField.Scroll + dvZ, r.t);
            if (ry < cs) { float want = cs - DiveCamDip; if (dvY > want) dvY += (want - dvY) * Mathf.Min(1f, dt * 6.0f); }
            // all of his travel, eased for the entry alone and then locked to him
            if (dvCam == 1) { dvX += (r.px - dvX) * Mathf.Min(1f, dt * 6.0f); if (Mathf.Abs(dvX - r.px) < 0.15f) dvCam = 2; }
            else dvX = r.px;
            camX = dvX; camY = dvY; camZ = dvZ;
        }
        else dvCam = 0;
        if (isle)
        {
            // the ride's own geometry, measured off the sand and off him (web 47108-47117)
            float g = island.Ground(), k = Mathf.Min(1f, dt * IsleCamK);
            camX += (r.px - camX) * k;
            camZ += ((r.pz + IsleCamBack) - camZ) * k;
            camY += ((g + IsleCamUp) - camY) * k;
        }
        transform.position = new Vector3(camX, camY, camZ);
        // the aim rides with the eye at the drop and distance of its rest place (4.9 up and 11 back,
        // looking at 1.05 up 14 ahead of the origin), so the pitch never changes (web 46894)
        var aim = new Vector3(lookX, camY - eyeUp + aimUp, camZ - 25f - swCam * 14.6f - glide * 16f);
        if (isle) { aim.y = island.Ground() + IsleAimUp; aim.z = r.pz - IsleAimAhead; }   // at HIM, not at a point fourteen feet in front of the origin (web 46898)
        if (diveShot)
        {
            // the aim swings round onto him on the same clock as the position, and is simply the aim once he is under
            float se = dive.Shot();
            float aw = under ? 1f : Mathf.Clamp01((dive.Launch - Dive.LaunchLoad) / 0.40f);
            float ae = aw * aw * (3f - 2f * aw);
            aim.x += (r.px - aim.x) * ae;
            aim.y += ((r.py + (DiveAimUp + (SwimAimUp - DiveAimUp) * se)) - aim.y) * ae;
            aim.z += ((r.pz - DiveAimAhead) - aim.z) * ae;
        }
        // the fork's turn, applied to the SHOT: eye and aim swung about the rider (web 47130-47137)
        float yaw = island != null ? island.Yaw : 0f;
        if (Mathf.Abs(yaw) > 0.001f)
        {
            float c = Mathf.Cos(yaw), sn = Mathf.Sin(yaw);
            var p = transform.position;
            float dx = p.x - r.px, dz = p.z - r.pz;
            transform.position = new Vector3(r.px + dx * c - dz * sn, p.y, r.pz + dx * sn + dz * c);
            dx = aim.x - r.px; dz = aim.z - r.pz;
            aim = new Vector3(r.px + dx * c - dz * sn, aim.y, r.pz + dx * sn + dz * c);
        }
        transform.LookAt(aim, Vector3.up);
        // speed on the lens; the lens stays the lens under the water and on the island, which have their own cameras (web 47154)
        bool heldLens = under || isle;
        float s = Mathf.Clamp01((r.eff - 16.2f) / (52f - 16.2f));
        camSpd = Mathf.Lerp(camSpd, heldLens ? camSpd : s, Mathf.Min(1f, dt * 2f));
        cam.fieldOfView = fov + FovFast * camSpd * camSpd;
        // no roll: the horizon stays level and only the rider leans into a carve
        // and the shot tips down the fall line, last, on the camera rather than the world (web 47172-47192):
        // lifted and nudged closer AFTER the aim, so the lift does not re-aim, then pitched. The water
        // really drops now, but nothing else follows it: the fall is anchored at him, so waterY stays
        // his own water and the web, too, measures the whole shot off that and nothing further down.
        float fw = chute != null ? chute.W : 0f;
        if (fw > 0.001f)
        {
            transform.position += new Vector3(0f, FallCamLift * fw, FallCamBack * fw);
            transform.Rotate(FallCamPitch * fw * Mathf.Rad2Deg, 0f, 0f, Space.Self);
        }
    }

    public float Speed => camSpd;
}
