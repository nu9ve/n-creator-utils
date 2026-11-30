//! On macOS the `nu9ve` binary carries an Info.plist in its `__TEXT,__info_plist` section, like a bundle
//! does: macOS 15 reads `NSLocalNetworkUsageDescription` and `NSBonjourServices` from it when the agent
//! (a LaunchAgent, not an app) first searches the local network for lights (nu9ve-lights-v1 §10).

use std::path::PathBuf;

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    let version = std::env::var("CARGO_PKG_VERSION").unwrap_or_default();
    let plist = format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>xyz.nu9ve.agent</string>
	<key>CFBundleName</key>
	<string>nu9ve</string>
	<key>CFBundleShortVersionString</key>
	<string>{version}</string>
	<key>CFBundleVersion</key>
	<string>{version}</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>NSLocalNetworkUsageDescription</key>
	<string>El agente de la suite nu9ve busca y controla tus luces (Philips Hue y TP-Link Kasa) en la red local.</string>
	<key>NSBonjourServices</key>
	<array>
		<string>_hue._tcp</string>
	</array>
</dict>
</plist>
"#
    );
    let out = PathBuf::from(std::env::var("OUT_DIR").expect("OUT_DIR")).join("Info.plist");
    std::fs::write(&out, plist).expect("Info.plist");
    println!(
        "cargo:rustc-link-arg-bin=nu9ve=-Wl,-sectcreate,__TEXT,__info_plist,{}",
        out.display()
    );
}
