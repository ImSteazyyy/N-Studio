//! Parametric plate shapes (Shape Studio).
//!
//! A shape is a radius at each angle, normalised so its largest radius is 1.
//! The mask, the anti-aliasing and the Dart preview
//! (lib/workspace/shape_geometry.dart) use the same formulas, so what the
//! preview shows is what the exported icon gets.

use std::f32::consts::PI;

/// Angular samples of the radius table.
pub const TABLE: usize = 1024;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShapeKind {
    /// Circle (radius 1 everywhere).
    Circle,
    /// Superellipse: the squircle family (exponent 2 = circle).
    Superellipse,
    /// Regular polygon with rounded corners (`sides` 3..8).
    Polygon,
    /// Scalloped flower (`sides` lobes 4..12, `depth`).
    Flower,
    /// Star (`sides` points 4..12, `inner` ratio, `corner` rounding).
    Star,
    /// Teardrop: a circle with one square corner (the tip) at 45 degrees.
    Teardrop,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ShapeSpec {
    pub kind: ShapeKind,
    /// Superellipse exponent, 2..12 (reference squircle 4.25).
    pub exponent: f32,
    /// Polygon sides 3..8, flower lobes or star points 4..12.
    pub sides: u32,
    /// Corner radius 0..1: polygon (fraction of the apothem), star (fraction of a point's width).
    pub corner: f32,
    /// Flower depth 0..0.3: how far the valleys dip, fraction of the radius.
    pub depth: f32,
    /// Star inner radius ratio 0.2..0.9.
    pub inner: f32,
    /// Corner smoothing 0..1: angular blur of the outline.
    pub smoothing: f32,
    /// Rotation in degrees.
    pub rotation: f32,
    /// Plate width as a fraction of the canvas, 0.8..1.0.
    pub size_ratio: f32,
}

impl Default for ShapeSpec {
    /// The reference squircle (the same plate as `squircle::Shape::default`).
    fn default() -> Self {
        ShapeSpec {
            kind: ShapeKind::Superellipse,
            exponent: 4.25,
            sides: 4,
            corner: 0.0,
            depth: 0.1,
            inner: 0.5,
            smoothing: 0.0,
            rotation: 0.0,
            size_ratio: 1.0,
        }
    }
}

impl ShapeSpec {
    /// Clamps every parameter to its range (out-of-range presets stay safe).
    pub fn sanitized(&self) -> ShapeSpec {
        let finite = |v: f32, d: f32| if v.is_finite() { v } else { d };
        ShapeSpec {
            kind: self.kind,
            exponent: finite(self.exponent, 4.25).clamp(2.0, 12.0),
            sides: self.sides.clamp(3, 12),
            corner: finite(self.corner, 0.0).clamp(0.0, 1.0),
            depth: finite(self.depth, 0.1).clamp(0.0, 0.3),
            inner: finite(self.inner, 0.5).clamp(0.2, 0.9),
            smoothing: finite(self.smoothing, 0.0).clamp(0.0, 1.0),
            rotation: finite(self.rotation, 0.0).rem_euclid(360.0),
            size_ratio: finite(self.size_ratio, 1.0).clamp(0.8, 1.0),
        }
    }
}

/// Radius at angle `i * 2pi / TABLE`, normalised so the maximum is 1.
pub fn radius_table(spec: &ShapeSpec) -> Vec<f32> {
    let s = spec.sanitized();
    let mut r: Vec<f32> = if s.kind == ShapeKind::Star {
        star_table(&s)
    } else {
        (0..TABLE).map(|i| raw_radius(&s, 2.0 * PI * i as f32 / TABLE as f32)).collect()
    };
    // corner smoothing: circular box blur, up to a 1/32 turn each side
    let h = (s.smoothing * TABLE as f32 / 32.0).round() as usize;
    if h > 0 {
        r = box_blur(&r, h);
    }
    // normalise so the rotated plate's bounding box half-width is 1: size_ratio
    // is then the box width as a fraction of the canvas (the old squircle rule)
    let rot = s.rotation.to_radians();
    let extent = (0..TABLE)
        .map(|i| {
            let t = 2.0 * PI * i as f32 / TABLE as f32 + rot;
            r[i] * t.cos().abs().max(t.sin().abs())
        })
        .fold(f32::MIN, f32::max)
        .max(1e-6);
    for v in &mut r {
        *v /= extent;
    }
    r
}

/// Interpolated radius at angle `theta` (radians) from a table of [`radius_table`].
pub fn radius_at(table: &[f32], theta: f32) -> f32 {
    let n = table.len();
    let u = theta.rem_euclid(2.0 * PI) / (2.0 * PI) * n as f32;
    let i0 = (u.floor() as usize) % n;
    let f = u - u.floor();
    table[i0] * (1.0 - f) + table[(i0 + 1) % n] * f
}

/// Alpha coverage 0..1 of the shape on a square canvas of `size` pixels.
/// The plate is centred and its largest radius is `size_ratio * size / 2`.
pub fn mask(size: u32, spec: &ShapeSpec) -> Vec<f32> {
    let s = spec.sanitized();
    let table = radius_table(&s);
    let half = crate::squircle::plate_half(size, s.size_ratio);
    let c = size as f32 / 2.0;
    let rot = s.rotation.to_radians();
    let mut m = vec![0.0f32; (size * size) as usize];
    for y in 0..size {
        for x in 0..size {
            let px = x as f32 + 0.5 - c;
            let py = y as f32 + 0.5 - c;
            let r = (px * px + py * py).sqrt();
            let rad = radius_at(&table, py.atan2(px) - rot) * half;
            m[(y * size + x) as usize] = (rad - r + 0.5).clamp(0.0, 1.0);
        }
    }
    m
}

fn raw_radius(s: &ShapeSpec, t: f32) -> f32 {
    match s.kind {
        ShapeKind::Circle => 1.0,
        ShapeKind::Superellipse => {
            let (c, sn) = (t.cos().abs(), t.sin().abs());
            (c.powf(s.exponent) + sn.powf(s.exponent)).powf(-1.0 / s.exponent)
        }
        ShapeKind::Teardrop => {
            // first quadrant: the square corner (tip) at 45 degrees
            let tt = t.rem_euclid(2.0 * PI);
            if tt > 0.0 && tt < PI / 2.0 {
                1.0 / t.cos().abs().max(t.sin().abs())
            } else {
                1.0
            }
        }
        ShapeKind::Flower => {
            let lobes = s.sides.clamp(4, 12) as f32;
            1.0 - s.depth * (1.0 - (lobes * t).cos()) / 2.0
        }
        ShapeKind::Polygon => polygon_radius(s.sides.clamp(3, 8), s.corner, t),
        ShapeKind::Star => 1.0,
    }
}

/// Rounded regular polygon: the inner polygon (apothem `a - r`) grown by a
/// disc of radius `r = corner * a`. The boundary is found by bisection on the
/// ray, using the exact distance to the inner polygon.
fn polygon_radius(k: u32, corner: f32, t: f32) -> f32 {
    let kf = k as f32;
    let a = (PI / kf).cos();
    let r = corner * a;
    let ai = a - r;
    let rv = ai / (PI / kf).cos();
    // vertices at (2i+1)pi/k, faces with normals at 2 i pi/k
    let verts: Vec<(f32, f32)> = (0..k)
        .map(|i| {
            let phi = (2 * i + 1) as f32 * PI / kf;
            (rv * phi.cos(), rv * phi.sin())
        })
        .collect();
    let (dx, dy) = (t.cos(), t.sin());
    let inside = |tt: f32| {
        let (px, py) = (tt * dx, tt * dy);
        dist_to_convex(px, py, &verts, ai, k) <= r + 1e-6
    };
    let (mut lo, mut hi) = (0.0f32, 2.0f32);
    for _ in 0..50 {
        let mid = 0.5 * (lo + hi);
        if inside(mid) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    lo
}

/// Distance from (px, py) to the convex polygon with the given vertices and
/// apothem `ai` (0 inside). Faces have normals at 2 i pi / k.
fn dist_to_convex(px: f32, py: f32, verts: &[(f32, f32)], ai: f32, k: u32) -> f32 {
    let kf = k as f32;
    let mut inside = true;
    for i in 0..k {
        let phi = 2.0 * i as f32 * PI / kf;
        if px * phi.cos() + py * phi.sin() > ai {
            inside = false;
            break;
        }
    }
    if inside {
        return 0.0;
    }
    let n = verts.len();
    let mut best = f32::MAX;
    for i in 0..n {
        let (ax, ay) = verts[i];
        let (bx, by) = verts[(i + 1) % n];
        let (ex, ey) = (bx - ax, by - ay);
        let l2 = (ex * ex + ey * ey).max(1e-12);
        let s = (((px - ax) * ex + (py - ay) * ey) / l2).clamp(0.0, 1.0);
        let (qx, qy) = (ax + s * ex - px, ay + s * ey - py);
        best = best.min((qx * qx + qy * qy).sqrt());
    }
    best
}

/// Star outline: 2P vertices alternating radius 1 and `inner`; the ray meets
/// the edge between two neighbouring vertices. Corner rounding is a 1D
/// opening then closing of the radius table (rounds tips and valleys).
fn star_table(s: &ShapeSpec) -> Vec<f32> {
    let p = s.sides.clamp(4, 12) as usize;
    let verts: Vec<(f32, f32)> = (0..2 * p)
        .map(|k| {
            let rho = if k % 2 == 0 { 1.0 } else { s.inner };
            let a = PI * k as f32 / p as f32;
            (rho * a.cos(), rho * a.sin())
        })
        .collect();
    let mut r: Vec<f32> = (0..TABLE)
        .map(|i| {
            let t = 2.0 * PI * i as f32 / TABLE as f32;
            let seg = (t / (PI / p as f32)).floor() as usize % (2 * p);
            let (a, b) = (verts[seg], verts[(seg + 1) % (2 * p)]);
            let e = (b.0 - a.0, b.1 - a.1);
            let d = (t.cos(), t.sin());
            let den = d.0 * e.1 - d.1 * e.0;
            (a.0 * e.1 - a.1 * e.0) / den
        })
        .collect();
    let h = (s.corner * TABLE as f32 / (4.0 * p as f32)).round() as usize;
    if h > 0 {
        r = circular_min_or_max(&r, h, f32::min);
        r = circular_min_or_max(&r, h, f32::max);
        r = circular_min_or_max(&r, h, f32::max);
        r = circular_min_or_max(&r, h, f32::min);
    }
    r
}

/// Sliding min or max over a circular window of half-width `h`.
fn circular_min_or_max(r: &[f32], h: usize, op: fn(f32, f32) -> f32) -> Vec<f32> {
    let n = r.len();
    (0..n)
        .map(|i| {
            let mut v = r[i];
            for d in 1..=h {
                v = op(v, r[(i + d) % n]);
                v = op(v, r[(i + n - d % n) % n]);
            }
            v
        })
        .collect()
}

/// Circular box blur, half-width `h`.
fn box_blur(r: &[f32], h: usize) -> Vec<f32> {
    let n = r.len();
    let w = (2 * h + 1) as f32;
    (0..n)
        .map(|i| {
            let sum: f32 = (0..=2 * h).map(|j| r[(i + n + j - h) % n]).sum();
            sum / w
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec(kind: ShapeKind) -> ShapeSpec {
        ShapeSpec { kind, ..ShapeSpec::default() }
    }

    /// Local maxima of a circular radius table (strict on the left, not on the right).
    fn peaks(r: &[f32]) -> usize {
        let n = r.len();
        (0..n).filter(|&i| r[i] > r[(i + n - 1) % n] && r[i] >= r[(i + 1) % n] && r[i] > 1e-3).count()
    }

    #[test]
    fn circle_matches_the_circle_formula() {
        let s = ShapeSpec { kind: ShapeKind::Circle, size_ratio: 1.0, ..ShapeSpec::default() };
        let size = 101;
        let m = mask(size, &s);
        let c = size as f32 / 2.0;
        let r = crate::squircle::plate_half(size, 1.0);
        for y in 0..size {
            for x in 0..size {
                let d = ((x as f32 + 0.5 - c).powi(2) + (y as f32 + 0.5 - c).powi(2)).sqrt();
                let want = (r - d + 0.5).clamp(0.0, 1.0);
                assert!((m[(y * size + x) as usize] - want).abs() < 1e-4);
            }
        }
    }

    #[test]
    fn reference_squircle_area_matches_the_squircle_module() {
        let size = 200;
        let a: f32 = mask(size, &ShapeSpec::default()).iter().sum();
        let b: f32 = crate::squircle::mask(size, &crate::squircle::Shape::default())
            .iter()
            .map(|&v| v as f32 / 255.0)
            .sum();
        assert!((a - b).abs() / b < 0.01, "area {a} vs {b}");
    }

    #[test]
    fn circle_area_ratio_is_pi_over_four_of_its_box() {
        // size_ratio 1: the disc fills pi/4 of the square canvas (the plate reaches the edge)
        let s = ShapeSpec { kind: ShapeKind::Circle, size_ratio: 1.0, ..ShapeSpec::default() };
        let size = 300;
        let a: f32 = mask(size, &s).iter().sum();
        let ratio = a / (size * size) as f32;
        let want = PI / 4.0;
        assert!((ratio - want).abs() < 0.001, "ratio {ratio} want {want}");
    }

    #[test]
    fn mirror_symmetry_for_polygons_stars_and_flowers() {
        let size = 128;
        let cases = [
            ShapeSpec { kind: ShapeKind::Polygon, sides: 6, corner: 0.2, ..ShapeSpec::default() },
            ShapeSpec { kind: ShapeKind::Star, sides: 6, inner: 0.5, corner: 0.3, ..ShapeSpec::default() },
            ShapeSpec { kind: ShapeKind::Flower, sides: 8, depth: 0.15, ..ShapeSpec::default() },
        ];
        for s in cases {
            let m = mask(size, &s);
            for y in 0..size {
                for x in 0..size {
                    let a = m[(y * size + x) as usize];
                    // mirror across the vertical axis, and the horizontal one
                    let b = m[(y * size + (size - 1 - x)) as usize];
                    let c = m[((size - 1 - y) * size + x) as usize];
                    assert!((a - b).abs() < 1e-3 && (a - c).abs() < 1e-3, "{:?} at {x},{y}", s.kind);
                }
            }
        }
    }

    #[test]
    fn edges_are_anti_aliased() {
        let m = mask(200, &ShapeSpec { kind: ShapeKind::Polygon, sides: 5, corner: 0.1, ..ShapeSpec::default() });
        let partial = m.iter().filter(|&&v| v > 0.02 && v < 0.98).count();
        let full = m.iter().filter(|&&v| v >= 0.98).count();
        assert!(partial > 100, "partial {partial}");
        assert!(full > 1000, "full {full}");
        assert!(m.iter().all(|&v| (0.0..=1.0).contains(&v)));
    }

    #[test]
    fn polygon_has_one_vertex_per_side() {
        for k in 3..=8u32 {
            let s = ShapeSpec { kind: ShapeKind::Polygon, sides: k, corner: 0.0, ..ShapeSpec::default() };
            let r = radius_table(&s);
            assert_eq!(peaks(&r), k as usize, "sides {k}");
        }
    }

    #[test]
    fn rounded_polygon_keeps_its_sides() {
        let s = ShapeSpec { kind: ShapeKind::Polygon, sides: 4, corner: 0.5, ..ShapeSpec::default() };
        assert_eq!(peaks(&radius_table(&s)), 4);
    }

    #[test]
    fn star_has_one_tip_per_point() {
        for p in [4u32, 5, 7, 12] {
            let s = ShapeSpec { kind: ShapeKind::Star, sides: p, inner: 0.5, corner: 0.0, ..ShapeSpec::default() };
            assert_eq!(peaks(&radius_table(&s)), p as usize, "points {p}");
        }
    }

    #[test]
    fn rounded_star_keeps_its_points() {
        let s = ShapeSpec { kind: ShapeKind::Star, sides: 5, inner: 0.5, corner: 0.3, ..ShapeSpec::default() };
        assert_eq!(peaks(&radius_table(&s)), 5);
    }

    #[test]
    fn flower_has_one_peak_per_lobe() {
        let s = ShapeSpec { kind: ShapeKind::Flower, sides: 9, depth: 0.2, ..ShapeSpec::default() };
        assert_eq!(peaks(&radius_table(&s)), 9);
    }

    #[test]
    fn teardrop_tip_points_at_45_degrees() {
        let r = radius_table(&spec(ShapeKind::Teardrop));
        let tip = (TABLE / 8) as usize;
        // the tip reaches the box corner: 1/sqrt(2) of the circle radius, scaled to the box
        assert!((r[tip] - 2f32.sqrt()).abs() < 1e-3, "tip {}", r[tip]);
        assert!(r[0] < r[tip] * 0.8);
    }

    /// Golden coverage values, also checked by test/shape_geometry_test.dart
    /// (the Dart painter must agree with these numbers).
    #[test]
    fn golden_samples_match_the_dart_mirror() {
        let specs = [
            ShapeSpec::default(),
            ShapeSpec { kind: ShapeKind::Polygon, sides: 5, corner: 0.3, rotation: 20.0, size_ratio: 0.9, ..ShapeSpec::default() },
            ShapeSpec { kind: ShapeKind::Star, sides: 6, inner: 0.5, corner: 0.3, ..ShapeSpec::default() },
            ShapeSpec { kind: ShapeKind::Flower, sides: 8, depth: 0.15, smoothing: 0.2, ..ShapeSpec::default() },
            ShapeSpec { kind: ShapeKind::Teardrop, size_ratio: 0.95, ..ShapeSpec::default() },
        ];
        // plate = full canvas (size_ratio 1.0, half-pixel AA margin)
        let expected: [[f32; 8]; 5] = [
            [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0],
            [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0],
            [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0],
            [1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 0.0],
            [1.0, 0.1673, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
        ];
        let pts = [(2u32, 32u32), (3, 20), (8, 8), (5, 50), (60, 32), (32, 61), (50, 50), (40, 4)];
        for (k, s) in specs.iter().enumerate() {
            let m = mask(64, s);
            let got: Vec<f32> = pts.iter().map(|&(x, y)| m[(y * 64 + x) as usize]).collect();
            for (j, g) in got.iter().enumerate() {
                assert!((g - expected[k][j]).abs() < 1e-3, "spec {k} point {j}: {g}");
            }
        }
    }

    #[test]
    fn sanitized_clamps_and_rejects_nan() {
        let s = ShapeSpec { exponent: 99.0, sides: 40, size_ratio: f32::NAN, ..ShapeSpec::default() }.sanitized();
        assert_eq!(s.exponent, 12.0);
        assert_eq!(s.sides, 12);
        assert_eq!(s.size_ratio, 1.0);
    }
}
