import SpriteKit
import simd

/// One pool ball on screen: a sprite shaded by a tiny fragment shader (a real lit sphere whose stripe band,
/// number disc and cue-ball dots roll with the ball) plus a soft drop shadow.
/// RENDERING ONLY: the orientation is visual and never feeds back into the rules.
final class EightBallBallNode {
    let number: Int
    let sprite = SKSpriteNode()
    let shadow = SKSpriteNode()
    /// Body -> world rotation (world: x right, y up the screen, z toward the viewer).
    private var orientation: simd_quatf
    private(set) var diameter: CGFloat = 12

    init(number: Int) {
        self.number = number
        // A stable "random" resting pose per ball so the rack doesn't look stamped.
        var h = UInt64(number &+ 1) &* 0x9E3779B97F4A7C15
        func next() -> Float { h ^= h >> 29; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 32; return Float(h % 10_000) / 10_000 }
        let tiltAxisAngle = next() * 2 * .pi
        let tilt = (number == 0 ? 0.9 : 0.15 + next() * 0.45)
        let spinZ = (next() - 0.5) * 1.4
        let axis = simd_float3(cos(tiltAxisAngle), sin(tiltAxisAngle), 0)
        orientation = simd_quatf(angle: tilt, axis: axis) * simd_quatf(angle: spinZ, axis: simd_float3(0, 0, 1))
        sprite.shader = EightBallBallNode.shader
        let c = EightBallArt.color(number)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let kind: Float = number == 0 ? 0 : (number >= 9 ? 2 : 1)
        sprite.setValue(SKAttributeValue(vectorFloat4: simd_float4(Float(r), Float(g), Float(b), 1)), forAttribute: "a_color")
        sprite.setValue(SKAttributeValue(float: kind), forAttribute: "a_kind")
        applyOrientation()
    }

    func setDiameter(_ d: CGFloat) {
        diameter = d
        sprite.texture = EightBallBallNode.numberTexture(number)
        sprite.size = CGSize(width: d, height: d)
        sprite.setValue(SKAttributeValue(float: Float(3.0 / max(4, d * GameArt.screenScale))), forAttribute: "a_aa")
        shadow.texture = EightBallBallNode.shadowTexture
        shadow.size = CGSize(width: d * 1.7, height: d * 1.7)
    }

    var position: CGPoint {
        get { sprite.position }
        set {
            sprite.position = newValue
            shadow.position = CGPoint(x: newValue.x + diameter * 0.16, y: newValue.y - diameter * 0.2)
        }
    }

    var isVisible: Bool {
        get { !sprite.isHidden }
        set { sprite.isHidden = !newValue; shadow.isHidden = !newValue }
    }

    /// Roll the ball by a table displacement (meters): rotation axis = z x d, angle = |d| / R.
    func roll(by d: Vec2) {
        let len = d.length
        guard len > 1e-7 else { return }
        let angle = Float(len / EightBallTable.ballRadius)
        let axis = simd_float3(Float(-d.y / len), Float(d.x / len), 0)
        orientation = simd_normalize(simd_quatf(angle: angle, axis: axis) * orientation)
        applyOrientation()
    }

    private func applyOrientation() {
        let m = simd_float3x3(orientation)
        sprite.setValue(SKAttributeValue(vectorFloat3: m.columns.0), forAttribute: "a_c0")
        sprite.setValue(SKAttributeValue(vectorFloat3: m.columns.1), forAttribute: "a_c1")
        sprite.setValue(SKAttributeValue(vectorFloat3: m.columns.2), forAttribute: "a_c2")
    }

    // MARK: Shared resources

    /// p = point on the unit disc, n = view normal, b = the same normal in ball (body) coordinates.
    /// Stripe balls: white caps around body ±y. Number discs at body ±z (on the stripe). Cue: two red dots at ±z.
    static let shader: SKShader = {
        let src = """
        void main() {
            vec2 p = v_tex_coord * 2.0 - 1.0;
            float r = length(p);
            if (r >= 1.0) { gl_FragColor = vec4(0.0); return; }
            float edge = 1.0 - smoothstep(1.0 - a_aa, 1.0, r);
            float z = sqrt(max(0.0, 1.0 - r * r));
            vec3 n = vec3(p.x, p.y, z);
            vec3 b = vec3(dot(a_c0, n), dot(a_c1, n), dot(a_c2, n));
            vec3 ivory = vec3(1.0, 0.985, 0.94);
            vec3 col = a_color.rgb;
            if (a_kind > 1.5) {
                float cap = smoothstep(0.53, 0.575, abs(b.y));
                col = mix(col, ivory, cap);
            }
            float bz = abs(b.z);
            if (a_kind > 0.5) {
                float disc = smoothstep(0.862, 0.884, bz);
                vec2 uv = vec2((b.z > 0.0 ? b.x : -b.x) * 1.04 + 0.5, b.y * 1.04 + 0.5);
                float ink = texture2D(u_texture, uv).a;
                vec3 discCol = mix(ivory, vec3(0.09, 0.09, 0.12), ink);
                col = mix(col, discCol, disc);
            } else {
                float spot = smoothstep(0.962, 0.972, bz);
                col = mix(col, vec3(0.86, 0.12, 0.14), spot);
            }
            vec3 L = normalize(vec3(-0.42, 0.62, 0.78));
            float diff = max(dot(n, L), 0.0);
            vec3 H = normalize(L + vec3(0.0, 0.0, 1.0));
            float spec = pow(max(dot(n, H), 0.0), 70.0);
            float sheen = pow(max(dot(n, H), 0.0), 8.0) * 0.12;
            vec3 lit = col * (0.38 + 0.72 * diff) + vec3(spec * 0.95 + sheen);
            float bounce = smoothstep(0.55, 1.0, r) * max(0.0, -p.y) * 0.18;
            lit += col * bounce;
            lit *= 1.0 - 0.32 * pow(1.0 - z, 2.0);
            gl_FragColor = vec4(lit * edge, edge);
        }
        """
        let s = SKShader(source: src)
        s.attributes = [SKAttribute(name: "a_c0", type: .vectorFloat3), SKAttribute(name: "a_c1", type: .vectorFloat3),
                        SKAttribute(name: "a_c2", type: .vectorFloat3), SKAttribute(name: "a_color", type: .vectorFloat4),
                        SKAttribute(name: "a_kind", type: .float), SKAttribute(name: "a_aa", type: .float)]
        return s
    }()

    /// The number ink, mapped over the number disc (the shader adds the ivory disc itself).
    static func numberTexture(_ n: Int) -> SKTexture {
        GameArt.texture("eb-num-\(n)", size: CGSize(width: 40, height: 40), scale: 2) { ctx, rect in
            guard n > 0 else { return }
            let font = Theme.font(n >= 10 ? 23 : 27, .heavy)
            GameArt.drawText("\(n)", font: font, color: .black, center: CGPoint(x: rect.midX, y: rect.midY + 0.5),
                             in: ctx, shadow: false)
            if n == 6 || n == 9 {
                ctx.setFillColor(UIColor.black.cgColor)
                ctx.fill(CGRect(x: rect.midX - 6, y: rect.midY + 12, width: 12, height: 2.2))
            }
        }
    }

    static let shadowTexture: SKTexture = GameArt.texture("eb-ball-shadow", size: CGSize(width: 48, height: 48), scale: 1) { ctx, rect in
        GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                               colors: [UIColor(white: 0, alpha: 0.55), UIColor(white: 0, alpha: 0.3), UIColor(white: 0, alpha: 0)],
                               locations: [0, 0.45, 1])
    }
}
