import Foundation

// The targets come from the web engine's `levels.ts`. The gains are measured here, by the same method, with the
// calibration test (`NU9VE_SOUND_CALIBRATE`): the web's table was measured through a compressor that starts ducked,
// so it reads short gestures up to 12 dB under what they really are. This native table is the suite's
// (nu9ve-sound-v1 §1, «Niveles»).

enum SoundLevels {
    /// The web recipe's version, the same as `data/sound/web-reference-v3.json`: a new recipe changes both.
    static let recipeVersion = 3

    static let table: [SoundTheme: [SoundGesture: Double]] = [
        // BEGIN CALIBRATION
        .light: [.hover: -0.12, .focus: -12.09, .select: -10.4, .tab: -8.15, .nav: -6.22, .toggleOn: -8.18, .toggleOff: -7.75, .expand: -5.82, .collapse: -6.89, .popupOpen: 2.03, .popupClose: 5.05, .drop: -6.47, .send: -1.1, .open: -7.21, .close: -6.84, .enter: -4.43, .back: -4.68, .undo: -3.22, .warning: -2.56, .success: -3.95, .error: -0.17, .discovery: -1.97, .shift: -0.28, .portal: 0.93, .achievement: -3.51, .startup: -6.45],
        .dark: [.hover: 2.9, .focus: -13.41, .select: -7.78, .tab: -8.59, .nav: -6.05, .toggleOn: -9.6, .toggleOff: -8.98, .expand: -8.16, .collapse: -9.06, .popupOpen: 7.6, .popupClose: 9.98, .drop: -6.78, .send: -1.68, .open: -8.67, .close: -8.65, .enter: -4.41, .back: -5.45, .undo: -5.78, .warning: -5.27, .success: -5.11, .error: -3.17, .discovery: -2.85, .shift: -2.02, .portal: -0.9, .achievement: -3.69, .startup: -7.78],
        .matrix: [.hover: 7.62, .focus: -5.17, .select: -3.39, .tab: 2.8, .nav: 5.35, .toggleOn: 3.32, .toggleOff: 4.2, .expand: 1.68, .collapse: 0.69, .popupOpen: 8.39, .popupClose: 8.8, .drop: 5.87, .send: 3.43, .open: -0.6, .close: -0.1, .enter: -0.63, .back: -0.75, .undo: 5.54, .warning: 6.06, .success: 4.98, .error: 5.47, .discovery: 7.42, .shift: 2.84, .portal: 3.82, .achievement: 6.6, .startup: 2.27],
        .cyber: [.hover: 1.8, .focus: -6.67, .select: -5.32, .tab: -0.47, .nav: 1.3, .toggleOn: -0.89, .toggleOff: -0.22, .expand: -1.48, .collapse: -2.2, .popupOpen: 11.03, .popupClose: 10.67, .drop: 0.54, .send: 2.1, .open: -2.9, .close: -2.64, .enter: -0.83, .back: -1.41, .undo: 2.22, .warning: 3.71, .success: 2.72, .error: 1.81, .discovery: 4.53, .shift: 0.99, .portal: -0.21, .achievement: 2.06, .startup: 0.95],
        .sangre: [.hover: 2.47, .focus: -9.1, .select: -6.87, .tab: -5.85, .nav: -4.27, .toggleOn: -5.66, .toggleOff: -5.53, .expand: -4.75, .collapse: -5.52, .popupOpen: 7.48, .popupClose: 7.9, .drop: -4.32, .send: -3.65, .open: -4.94, .close: -5.34, .enter: -1.11, .back: -2.04, .undo: -2.5, .warning: -1.17, .success: 0.33, .error: -1.32, .discovery: 3.46, .shift: 1.58, .portal: 2.37, .achievement: 0.49, .startup: -2.3],
        .win99: [.hover: -11.19, .focus: -8.77, .select: -14.42, .tab: -7.72, .nav: -7.09, .toggleOn: -6.89, .toggleOff: -6.85, .expand: -3.05, .collapse: -4.03, .popupOpen: 5.69, .popupClose: 7.38, .drop: -7.4, .send: -0.46, .open: -3.7, .close: -3.8, .enter: -2.2, .back: -2.14, .undo: -0.28, .warning: 1.13, .success: 0.47, .error: 0.1, .discovery: 2.93, .shift: 2.73, .portal: 3.69, .achievement: 0.47, .startup: -2.04],
        .pixel: [.hover: 0.11, .focus: -7.05, .select: -15.0, .tab: -7.36, .nav: -8.45, .toggleOn: -6.29, .toggleOff: -5.85, .expand: -2.05, .collapse: -2.28, .popupOpen: 7.4, .popupClose: 8.59, .drop: -6.41, .send: -4.26, .open: -3.25, .close: -3.05, .enter: -3.08, .back: -2.94, .undo: 0.77, .warning: 1.33, .success: 1.51, .error: -2.9, .discovery: 4.45, .shift: -1.43, .portal: -0.85, .achievement: 0.2, .startup: -1.31],
        .bitcoin: [.hover: 4.34, .focus: -9.92, .select: -10.32, .tab: -7.3, .nav: -5.34, .toggleOn: -7.34, .toggleOff: -6.94, .expand: -4.18, .collapse: -5.13, .popupOpen: 3.96, .popupClose: 7.35, .drop: -5.75, .send: -1.59, .open: -6.5, .close: -6.1, .enter: -3.44, .back: -3.37, .undo: -2.24, .warning: -1.92, .success: -3.4, .error: 1.39, .discovery: -1.35, .shift: 0.9, .portal: 2.5, .achievement: -3.35, .startup: -5.61],
        .y2k: [.hover: 2.48, .focus: -2.06, .select: -10.44, .tab: -3.77, .nav: -2.92, .toggleOn: -2.48, .toggleOff: -2.32, .expand: 4.43, .collapse: 3.35, .popupOpen: 1.4, .popupClose: 3.96, .drop: -3.57, .send: -11.63, .open: 1.12, .close: 2.01, .enter: -1.9, .back: -1.83, .undo: 6.83, .warning: 8.21, .success: 5.92, .error: 10.07, .discovery: 8.3, .shift: 0.31, .portal: 0.83, .achievement: 4.27, .startup: 4.06],
        .nora94: [.hover: -8.14, .focus: -14.19, .select: 0.31, .tab: -8.2, .nav: -8.28, .toggleOn: -8.79, .toggleOff: -8.56, .expand: -9.59, .collapse: -11.37, .popupOpen: 4.06, .popupClose: 6.11, .drop: -2.09, .send: -3.9, .open: -8.92, .close: -9.32, .enter: -5.57, .back: -4.1, .undo: -6.08, .warning: -5.25, .success: -3.36, .error: 15.1, .discovery: -0.85, .shift: -1.0, .portal: -1.79, .achievement: -2.95, .startup: -6.31]
        // END CALIBRATION
    ]

    /// The web's level targets: the loudness and true-peak ceiling of each gesture.
    static let targets: [SoundGesture: (loudness: Double, truePeakMax: Double)] = [
        .hover: (-37, -20),
        .focus: (-33, -16),
        .select: (-30, -14),
        .tab: (-31, -14),
        .nav: (-32, -15),
        .toggleOn: (-30, -14),
        .toggleOff: (-31, -14),
        .expand: (-32, -15),
        .collapse: (-34, -16),
        .popupOpen: (-31, -14),
        .popupClose: (-34, -16),
        .drop: (-29, -12),
        .send: (-28, -11),
        .open: (-25, -9),
        .close: (-27, -9),
        .enter: (-24, -8),
        .back: (-26, -9),
        .warning: (-25, -9),
        .undo: (-27, -10),
        .error: (-23, -7),
        .startup: (-22, -6),
        .success: (-18, -4),
        .discovery: (-16, -4),
        .shift: (-20, -5),
        .portal: (-17, -4),
        .achievement: (-14, -3)
    ]
}
