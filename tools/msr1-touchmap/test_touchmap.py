#!/usr/bin/env python3
"""Tests for the layout->matrix maths. No display, no board: pure geometry.

The parity case matters most: it asserts the tool reproduces the matrix that is installed and
known to work for the two-monitor layout recorded in docs/platform/touchscreen.md, so the
generator cannot silently drift from the verified result.
"""

import sys
import unittest

from touchmap import (
    Monitor,
    TRANSFORMS,
    calibration_matrix,
    fmt_matrix,
    hid_instance_names,
    mat_mul,
    normalize,
    pick_target,
    render_rule,
    rotate_matrix,
    stage_bounds,
    validate_rule,
)


class Stage(unittest.TestCase):
    def test_documented_layout(self):
        """DP-3 2560x1440 @0,0 + DP-2 1920x1080 @2560,0 -> stage 4480x1440."""
        mons = [
            Monitor("DP-3", 0, 0, 2560, 1440),
            Monitor("DP-2", 2560, 0, 1920, 1080),
        ]
        self.assertEqual(stage_bounds(mons), (4480, 1440))

    def test_stage_is_extent_not_sum(self):
        """A monitor stacked above another must not inflate the stage width."""
        mons = [Monitor("A", 0, 0, 2560, 1440), Monitor("B", 0, 1440, 1920, 1080)]
        self.assertEqual(stage_bounds(mons), (2560, 2520))


class Parity(unittest.TestCase):
    def test_matches_installed_matrix(self):
        """The working installed matrix: 0.428571 0 0.571429 0 0.75 0."""
        target = Monitor("DP-2", 2560, 0, 1920, 1080)
        got = calibration_matrix(target, 4480, 1440)
        self.assertEqual(fmt_matrix(got), "0.428571 0 0.571429 0 0.75 0")

    def test_single_monitor_is_identity(self):
        """One monitor filling the stage: touch maps 1:1, no compensation."""
        target = Monitor("DP-1", 0, 0, 1920, 1080)
        got = calibration_matrix(target, 1920, 1080)
        self.assertEqual(fmt_matrix(got), "1 0 0 0 1 0")

    def test_monitor_on_the_left(self):
        """Touch panel on the left of a stage -> c = 0, not 0.571."""
        target = Monitor("DP-2", 0, 0, 1920, 1080)
        mons = [target, Monitor("DP-3", 1920, 0, 2560, 1440)]
        sw, sh = stage_bounds(mons)
        self.assertEqual(fmt_matrix(calibration_matrix(target, sw, sh)),
                         "0.428571 0 0 0 0.75 0")

    def test_vertical_offset(self):
        """Panel offset in Y must show up in f, and Y scale in e."""
        target = Monitor("DP-2", 2560, 360, 1920, 1080)
        mons = [target, Monitor("DP-3", 0, 0, 2560, 1800)]
        sw, sh = stage_bounds(mons)
        self.assertEqual((sw, sh), (4480, 1800))
        # e = 1080/1800 = 0.6, f = 360/1800 = 0.2
        self.assertEqual(fmt_matrix(calibration_matrix(target, sw, sh)),
                         "0.428571 0 0.571429 0 0.6 0.2")


class Rule(unittest.TestCase):
    def test_rule_is_one_line_per_rule(self):
        """Measured trap: udev rules must not use backslash continuation."""
        body = render_rule(0x27C0, 0x0859, "0.428571 0 0.571429 0 0.75 0")
        rules = [ln for ln in body.splitlines() if ln and not ln.startswith("#")]
        self.assertEqual(len(rules), 1, body)
        self.assertNotIn("\\", body)

    def test_rule_carries_ids_and_matrix(self):
        body = render_rule(0x27C0, 0x0859, "0.5 0 0.5 0 0.5 0")
        self.assertIn('ID_USB_VENDOR_ID}=="27c0"', body)
        self.assertIn('ID_USB_MODEL_ID}=="0859"', body)
        # Only the hid-multitouch interface (:1.0 -> num 00) may get a touch calibration;
        # the sibling pointer interface must not.
        self.assertIn('ID_USB_INTERFACE_NUM}=="00"', body)
        self.assertIn('ENV{LIBINPUT_CALIBRATION_MATRIX}="0.5 0 0.5 0 0.5 0"', body)
        # The trap that cost time: matching on ATTRS{idVendor}+ATTRS{idProduct}+bInterfaceNumber
        # does not match this device; only the ID_USB_* env keys do.
        self.assertNotIn("ATTRS{idVendor}", body)


class Rotation(unittest.TestCase):
    def test_all_transforms_map_unit_square_into_unit_square(self):
        """Every transform must keep the corners inside [0,1] and cover the square."""
        for idx in range(len(TRANSFORMS)):
            r = rotate_matrix(idx)
            for (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1), (0.5, 0.5)]:
                nx = r[0] * x + r[1] * y + r[2]
                ny = r[3] * x + r[4] * y + r[5]
                self.assertTrue(-1e-9 <= nx <= 1 + 1e-9, f"{TRANSFORMS[idx]} x {x},{y} -> {nx}")
                self.assertTrue(-1e-9 <= ny <= 1 + 1e-9, f"{TRANSFORMS[idx]} y {x},{y} -> {ny}")

    def test_rotation_90_swaps_the_rect_axes(self):
        """A 90-deg rotated 1920x1080 panel occupies a 1080x1920 logical rect."""
        target = Monitor("DP-2", 0, 0, 1920, 1080, transform=1)
        # Mutter reports the logical rect already rotated, so ask for 1080x1920 stage.
        got = calibration_matrix(Monitor("DP-2", 0, 0, 1080, 1920, transform=1), 1080, 1920)
        self.assertTrue(got is not None)
        self.assertEqual(fmt_matrix(rotate_matrix(1)), "0 -1 1 1 0 0")

    def test_180_flips_both_axes_and_offsets(self):
        r = rotate_matrix(2)
        self.assertEqual(fmt_matrix(r), "-1 0 1 0 -1 1")
        self.assertAlmostEqual(r[0] * 0 + r[1] * 0 + r[2], 1.0)  # (0,0) -> (1,1)


class Compose(unittest.TestCase):
    def test_identity_left_neutral(self):
        ident = (1, 0, 0, 0, 1, 0)
        m = (0.5, 0, 0.25, 0, 0.5, 0.1)
        self.assertEqual(mat_mul(m, ident), m)
        self.assertEqual(mat_mul(ident, m), m)

    def test_translate_then_scale_order_matters(self):
        a = (1, 0, 0.5, 0, 1, 0)
        b = (0.5, 0, 0, 0, 0.5, 0)
        self.assertNotEqual(mat_mul(a, b), mat_mul(b, a))


class Format(unittest.TestCase):
    def test_trims_zeros(self):
        self.assertEqual(fmt_matrix((0.5, 0.0, 0.0, 0.0, 1.0, 0.0)), "0.5 0 0 0 1 0")

    def test_digits(self):
        self.assertEqual(fmt_matrix((1 / 3, 0, 0, 0, 1, 0), digits=4), "0.3333 0 0 0 1 0")


class Selection(unittest.TestCase):
    """Target resolution. Connector names drift between boots on this board (card probe
    order); the EDID vendor string does not, so it must be able to win, and an empty
    selector must mean refuse - never 'whichever output mutter listed first'."""

    MONS = [Monitor("DP-1", 0, 0, 1920, 1080, pnp="XYK"),
            Monitor("DP-3", 1920, 0, 2560, 1440, pnp="HPD")]

    def test_empty_selectors_match_nothing(self):
        self.assertIsNone(pick_target(self.MONS, "", ""))
        self.assertIsNone(pick_target(self.MONS, None, None))

    def test_edid_identity_survives_connector_rename(self):
        got = pick_target(self.MONS, None, "xyk")
        self.assertIsNotNone(got)
        self.assertEqual(got.name, "DP-1")

    def test_explicit_name_beats_edid(self):
        self.assertEqual(pick_target(self.MONS, "DP-3", "XYK").name, "DP-3")

    def test_missing_name_refuses_rather_than_falling_back(self):
        self.assertIsNone(pick_target(self.MONS, "DP-9", "XYK"))


class HidNames(unittest.TestCase):
    def test_case_and_shape(self):
        """Measured trap: sysfs instance names carry upper-case hex
        (0003:27C0:0859.0004); the shipped lower-case pattern under drivers/ matched no
        path at all, so the HID re-probe that mutter needs was dead code."""
        entries = ["bind", "unbind", "new_id", "0003:27C0:0859.0004",
                   "0003:27C0:0859.0006", "0003:04F3:310C.0002"]
        self.assertEqual(hid_instance_names(entries, 0x27C0, 0x0859),
                         ["0003:27C0:0859.0004", "0003:27C0:0859.0006"])


class NormalizeStage(unittest.TestCase):
    def test_negative_origin_shifts_everything(self):
        mons = normalize([Monitor("A", -2560, 0, 2560, 1440),
                          Monitor("B", 0, 0, 1920, 1080)])
        self.assertEqual(stage_bounds(mons), (4480, 1440))
        self.assertEqual((mons[0].x, mons[1].x), (0, 2560))

    def test_already_normalized_layout_unchanged(self):
        mons = normalize([Monitor("A", 0, 0, 2560, 1440)])
        self.assertEqual((mons[0].x, mons[0].y), (0, 0))


class InstallValidation(unittest.TestCase):
    def test_accepts_rendered_rule(self):
        body = render_rule(0x27C0, 0x0859, "0.428571 0 0.571429 0 0.75 0")
        ok, matrix, why = validate_rule(body, 0x27C0, 0x0859)
        self.assertTrue(ok, why)
        self.assertEqual(matrix, "0.428571 0 0.571429 0 0.75 0")

    def test_refuses_continuation(self):
        self.assertFalse(validate_rule('SUBSYSTEM=="input"\\\n', 0x27C0, 0x0859)[0])

    def test_refuses_wrong_device(self):
        bad = render_rule(0x1234, 0x5678, "1 0 0 0 1 0")
        self.assertFalse(validate_rule(bad, 0x27C0, 0x0859)[0])

    def test_refuses_garbage(self):
        self.assertFalse(validate_rule("SUBSYSTEM==\"input\"\nSUBSYSTEM==\"input\"\n",
                                       0x27C0, 0x0859)[0])

    def test_refuses_smuggled_action(self):
        """Every keyword check passes on this line (subsystem, both ids, interface 00, a valid
        six-float matrix) - and udev would run RUN+= as root during the trigger this very
        install path fires. The canonical byte-equality check is what refuses it."""
        line = ('SUBSYSTEM=="input", ENV{ID_USB_VENDOR_ID}=="27c0", '
                'ENV{ID_USB_MODEL_ID}=="0859", ENV{ID_USB_INTERFACE_NUM}=="00", '
                'ENV{LIBINPUT_CALIBRATION_MATRIX}="1 0 0 0 1 0", '
                'RUN+="/usr/bin/id > /tmp/pwned"')
        ok, _, why = validate_rule(line + "\n", 0x27C0, 0x0859)
        self.assertFalse(ok)
        self.assertIn("canonical", why)

    def test_refuses_reordered_canonical(self):
        """Only the byte-identical rendered line installs - same keys in another order is
        refused too, so the guard cannot be whittled down key by key later."""
        reordered = ('SUBSYSTEM=="input", ENV{ID_USB_VENDOR_ID}=="27c0", '
                     'ENV{ID_USB_INTERFACE_NUM}=="00", ENV{ID_USB_MODEL_ID}=="0859", '
                     'ENV{LIBINPUT_CALIBRATION_MATRIX}="1 0 0 0 1 0"')
        self.assertFalse(validate_rule(reordered + "\n", 0x27C0, 0x0859)[0])


class RotatedSize(unittest.TestCase):
    def test_logical_swaps_for_90(self):
        """A 90-rotated panel's logical rect swaps width and height; the matrix scales
        into that swapped rect (the shipped version kept the unrotated size)."""
        m = Monitor("DP-1", 0, 0, 1920, 1080, transform=1)
        self.assertEqual(m.logical, (1080, 1920))
        got = calibration_matrix(m, 1080, 1920)
        self.assertEqual(fmt_matrix(got), "0 -1 1 1 0 0")


if __name__ == "__main__":
    sys.exit(unittest.main(verbosity=2))
