//! Which microphone a meeting records from.
//!
//! 1. The microphone the user picked in Settings, while it is connected.
//! 2. Otherwise the system default, except that a Bluetooth headset's mic is
//!    swapped for the built-in one (opening it drops the headset's playback
//!    into low-quality call mode) when "avoid Bluetooth" is on.
//!
//! A picked microphone that is unplugged falls back to rule 2 without
//! forgetting the choice, so it is used again when it comes back.

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct InputDeviceInfo {
    pub uid: String,
    pub name: String,
    pub is_bluetooth: bool,
    pub is_built_in: bool,
}

/// The uid of the device to record from instead of the system default, or
/// None to record from the default.
#[uniffi::export]
pub fn choose_input_device(
    devices: Vec<InputDeviceInfo>,
    default_uid: Option<String>,
    picked_uid: Option<String>,
    avoid_bluetooth: bool,
) -> Option<String> {
    if let Some(picked) = picked_uid.filter(|uid| !uid.is_empty()) {
        if devices.iter().any(|d| d.uid == picked) {
            return (Some(&picked) != default_uid.as_ref()).then_some(picked);
        }
    }
    let current = devices.iter().find(|d| Some(&d.uid) == default_uid.as_ref())?;
    if !(avoid_bluetooth && current.is_bluetooth) {
        return None;
    }
    devices.iter().find(|d| d.is_built_in).map(|d| d.uid.clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn device(uid: &str, bluetooth: bool, built_in: bool) -> InputDeviceInfo {
        InputDeviceInfo { uid: uid.into(), name: uid.into(), is_bluetooth: bluetooth, is_built_in: built_in }
    }

    fn devices() -> Vec<InputDeviceInfo> {
        vec![device("builtin", false, true), device("airpods", true, false), device("usb", false, false)]
    }

    #[test]
    fn a_picked_microphone_wins_while_connected() {
        assert_eq!(choose_input_device(devices(), Some("builtin".into()), Some("usb".into()), true), Some("usb".into()));
        // Even a Bluetooth one, when the user asked for it.
        assert_eq!(choose_input_device(devices(), Some("builtin".into()), Some("airpods".into()), true), Some("airpods".into()));
        // Picking the default is the same as the default.
        assert_eq!(choose_input_device(devices(), Some("usb".into()), Some("usb".into()), true), None);
    }

    #[test]
    fn an_unplugged_pick_falls_back_to_the_default_rules() {
        assert_eq!(choose_input_device(devices(), Some("airpods".into()), Some("gone".into()), true), Some("builtin".into()));
        assert_eq!(choose_input_device(devices(), Some("usb".into()), Some("gone".into()), true), None);
    }

    #[test]
    fn bluetooth_default_is_swapped_only_when_asked() {
        assert_eq!(choose_input_device(devices(), Some("airpods".into()), None, true), Some("builtin".into()));
        assert_eq!(choose_input_device(devices(), Some("airpods".into()), None, false), None);
        assert_eq!(choose_input_device(vec![device("airpods", true, false)], Some("airpods".into()), None, true), None);
        assert_eq!(choose_input_device(devices(), None, Some(String::new()), true), None);
    }
}
