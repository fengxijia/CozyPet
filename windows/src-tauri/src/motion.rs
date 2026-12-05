/// Logical points / second; independent from the GIF playback rate (0.64).
pub const SPEED: f64 = 48.64;

pub fn advance(x: f64, right: bool, elapsed: f64, min: f64, max: f64, scale: f64) -> (f64, bool) {
    let max = max.max(min);
    let next = (x + elapsed.clamp(0.0, 0.05) * SPEED * scale * if right { 1.0 } else { -1.0 }).clamp(min, max);
    (next, if next <= min { true } else if next >= max { false } else { right })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn both_directions_cover_the_same_distance_even_with_rounding() {
        let (mut left, mut right) = (1000.0, 1000.0);
        for _ in 0..600 {
            left = advance(left, false, 1.0 / 60.0, 0.0, 3000.0, 1.0).0;
            right = advance(right, true, 1.0 / 60.0, 0.0, 3000.0, 1.0).0;
        }
        assert!(((1000.0-left)-(right-1000.0)).abs() < 0.00001);
        assert!((right-1000.0-486.4).abs() < 0.00001);
    }
    #[test]
    fn turns_at_work_area_edges_and_handles_negative_monitor_coordinates() {
        assert_eq!(advance(-1919.0, false, 0.05, -1920.0, -260.0, 1.0), (-1920.0, true));
        assert_eq!(advance(-261.0, true, 0.05, -1920.0, -260.0, 1.0), (-260.0, false));
    }
    #[test]
    fn scaling_and_stalls_do_not_change_logical_speed_or_teleport() {
        assert_eq!(advance(100.0, true, 4.0, 0.0, 1000.0, 2.0).0, 104.864);
    }
}
