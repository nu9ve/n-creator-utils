//! CLIP v2 resources as the suite's inventory, and states as CLIP v2 bodies.

use nu9ve_lights::{
    Bridge, BridgeState, Capability, Fixture, Group, Scene, Snapshot, State, Update,
};
use serde_json::{Map, Value, json};
use std::collections::HashMap;

/// The resources read from a bridge, by type (`light`, `device`, `room`…), each the `data` of its GET.
pub type Resources = HashMap<String, Vec<Value>>;

pub const TYPES: [&str; 7] = [
    "bridge",
    "device",
    "light",
    "room",
    "zone",
    "scene",
    "zigbee_connectivity",
];

/// What the protocol needs to remember between a snapshot and its updates.
#[derive(Clone, Debug, Default)]
pub struct Index {
    /// device id → its light ids.
    pub lights_of_device: HashMap<String, Vec<String>>,
    /// zigbee_connectivity id → device id.
    pub device_of_connectivity: HashMap<String, String>,
    /// suite group id → grouped_light id.
    pub grouped_light: HashMap<String, String>,
}

fn rid(v: &Value) -> Option<String> {
    v["rid"].as_str().map(str::to_owned)
}

fn text(v: &Value) -> Option<String> {
    v.as_str().map(str::to_owned)
}

/// The state shown by a CLIP v2 light (or the fields of one in an update).
pub fn light_state(light: &Value) -> State {
    let mut s = State {
        on: light["on"]["on"].as_bool(),
        brightness: light["dimming"]["brightness"].as_f64(),
        ..State::default()
    };
    let ct = &light["color_temperature"];
    let mirek_valid = ct["mirek_valid"].as_bool();
    if let Some(m) = ct["mirek"].as_u64().and_then(|m| u16::try_from(m).ok())
        && mirek_valid != Some(false)
    {
        s.mirek = Some(m);
    } else if let (Some(x), Some(y)) = (
        light["color"]["xy"]["x"].as_f64(),
        light["color"]["xy"]["y"].as_f64(),
    ) {
        s.xy = Some([x, y]);
    }
    s
}

fn capabilities(light: &Value) -> Vec<Capability> {
    let mut c = vec![Capability::On];
    if light.get("dimming").is_some() {
        c.push(Capability::Brightness);
    }
    if light.get("color").is_some() {
        c.push(Capability::Color);
    }
    if light.get("color_temperature").is_some() {
        c.push(Capability::Temperature);
    }
    if light.get("gradient").is_some() {
        c.push(Capability::Gradient);
    }
    c
}

/// The inventory of one bridge, with ids `hue:…`.
pub fn snapshot(bridge_id: &str, r: &Resources) -> (Snapshot, Index) {
    let list = |t: &str| r.get(t).map(Vec::as_slice).unwrap_or_default();
    let devices: HashMap<String, &Value> = list("device")
        .iter()
        .filter_map(|d| Some((text(&d["id"])?, d)))
        .collect();
    let mut index = Index::default();
    for l in list("light") {
        if let (Some(id), Some(owner)) = (text(&l["id"]), rid(&l["owner"])) {
            index.lights_of_device.entry(owner).or_default().push(id);
        }
    }
    let mut unreachable: Vec<String> = Vec::new();
    for z in list("zigbee_connectivity") {
        if let (Some(id), Some(owner)) = (text(&z["id"]), rid(&z["owner"])) {
            if z["status"].as_str().is_some_and(|s| s != "connected") {
                unreachable.push(owner.clone());
            }
            index.device_of_connectivity.insert(id, owner);
        }
    }
    // Rooms hold devices, zones hold lights (or devices).
    let mut groups = Vec::new();
    let mut room_of_light: HashMap<String, String> = HashMap::new();
    for (kind, items) in [("room", list("room")), ("zone", list("zone"))] {
        for g in items {
            let Some(id) = text(&g["id"]) else { continue };
            let suite_id = format!("hue:{kind}:{id}");
            let mut members = Vec::new();
            for child in g["children"].as_array().into_iter().flatten() {
                let Some(c) = rid(child) else { continue };
                match child["rtype"].as_str() {
                    Some("device") => {
                        members.extend(index.lights_of_device.get(&c).cloned().unwrap_or_default())
                    }
                    Some("light") => members.push(c),
                    _ => {}
                }
            }
            let members: Vec<String> = members.into_iter().map(|m| format!("hue:{m}")).collect();
            if kind == "room" {
                for m in &members {
                    room_of_light.insert(m.clone(), suite_id.clone());
                }
            }
            let grouped = g["services"]
                .as_array()
                .into_iter()
                .flatten()
                .find(|s| s["rtype"] == "grouped_light")
                .and_then(rid);
            if let Some(gl) = &grouped {
                index.grouped_light.insert(suite_id.clone(), gl.clone());
            }
            groups.push(Group {
                id: suite_id,
                name: text(&g["metadata"]["name"]).unwrap_or_default(),
                members,
                native: grouped.is_some(),
            });
        }
    }
    let mut fixtures = Vec::new();
    for l in list("light") {
        let Some(id) = text(&l["id"]) else { continue };
        let owner = rid(&l["owner"]).unwrap_or_default();
        let device = devices.get(&owner);
        let product = device.map(|d| &d["product_data"]);
        let suite_id = format!("hue:{id}");
        let name = device
            .and_then(|d| text(&d["metadata"]["name"]))
            .or_else(|| text(&l["metadata"]["name"]))
            .unwrap_or_default();
        fixtures.push(Fixture {
            room: room_of_light.get(&suite_id).cloned(),
            id: suite_id,
            brand: "hue".into(),
            model: product.and_then(|p| text(&p["model_id"])),
            firmware: product.and_then(|p| text(&p["software_version"])),
            name,
            capabilities: capabilities(l),
            bridge: Some(format!("hue:bridge:{bridge_id}")),
            reachable: !unreachable.contains(&owner),
            state: light_state(l),
            extra: Map::new(),
            read_only: None,
        });
    }
    let scenes = list("scene")
        .iter()
        .filter_map(|s| {
            let id = text(&s["id"])?;
            let group = match (rid(&s["group"]), s["group"]["rtype"].as_str()) {
                (Some(g), Some(kind @ ("room" | "zone"))) => Some(format!("hue:{kind}:{g}")),
                _ => None,
            };
            Some(Scene {
                id: format!("hue:scene:{id}"),
                name: text(&s["metadata"]["name"]).unwrap_or_default(),
                group,
                active: s["status"]["active"]
                    .as_str()
                    .is_some_and(|a| a != "inactive"),
            })
        })
        .collect();
    let bridge_device = list("bridge")
        .first()
        .and_then(|b| rid(&b["owner"]))
        .and_then(|o| devices.get(&o).copied());
    let bridge = Bridge {
        id: format!("hue:bridge:{bridge_id}"),
        brand: "hue".into(),
        model: bridge_device.and_then(|d| text(&d["product_data"]["model_id"])),
        name: bridge_device.and_then(|d| text(&d["metadata"]["name"])),
        firmware: bridge_device.and_then(|d| text(&d["product_data"]["software_version"])),
        state: BridgeState::Paired,
    };
    (
        Snapshot {
            bridges: vec![bridge],
            fixtures,
            groups,
            scenes,
        },
        index,
    )
}

/// The body of a PUT to a light or a grouped light.
pub fn body(state: &State, transition_ms: u32) -> Value {
    let mut v = json!({"dynamics": {"duration": transition_ms}});
    if let Some(on) = state.on {
        v["on"] = json!({"on": on});
    }
    if let Some(b) = state.brightness {
        v["dimming"] = json!({"brightness": b});
    }
    if let Some([x, y]) = state.xy {
        v["color"] = json!({"xy": {"x": x, "y": y}});
    }
    if let Some(m) = state.mirek {
        v["color_temperature"] = json!({"mirek": m});
    }
    v
}

pub fn recall(transition_ms: u32) -> Value {
    json!({"recall": {"action": "active", "duration": transition_ms}})
}

/// The updates in one SSE event's data.
pub fn updates(data: &str, index: &Index) -> Vec<Update> {
    let Ok(Value::Array(events)) = serde_json::from_str::<Value>(data) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    let mut inventory = false;
    for e in &events {
        let update = e["type"] == "update";
        for item in e["data"].as_array().into_iter().flatten() {
            match (update, item["type"].as_str()) {
                (true, Some("light")) => {
                    if let Some(id) = text(&item["id"]) {
                        let state = light_state(item);
                        if !state.is_empty() {
                            out.push(Update::State {
                                fixture: format!("hue:{id}"),
                                state,
                                reachable: None,
                            });
                        }
                    }
                }
                (true, Some("zigbee_connectivity")) => {
                    let device =
                        text(&item["id"]).and_then(|z| index.device_of_connectivity.get(&z));
                    if let (Some(device), Some(status)) = (device, item["status"].as_str()) {
                        for light in index.lights_of_device.get(device).into_iter().flatten() {
                            out.push(Update::State {
                                fixture: format!("hue:{light}"),
                                state: State::default(),
                                reachable: Some(status == "connected"),
                            });
                        }
                    }
                }
                // Groups and their brightness follow from their lights.
                (
                    true,
                    Some(
                        "grouped_light" | "button" | "motion" | "temperature" | "light_level"
                        | "device_power" | "entertainment" | "relative_rotary",
                    ),
                ) => {}
                _ => inventory = true,
            }
        }
    }
    if inventory {
        out.push(Update::Inventory);
    }
    out
}
