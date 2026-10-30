//! Fallback plans and credit packs, for before or without a successful fetch of
//! `subscription_plans`. The server row always wins when one arrives.
//!
//! `billing_catalogue.json` is the one source. Clients decode it through this
//! export; the macOS test `BillingConstantsParityTests` pins the web and Windows
//! fallback values to it until they read it too.

const CATALOGUE: &str = include_str!("billing_catalogue.json");

#[uniffi::export]
pub fn billing_catalogue_json() -> String {
    CATALOGUE.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalogue_parses_and_lists_every_plan_and_pack() {
        let catalogue: serde_json::Value = serde_json::from_str(CATALOGUE).unwrap();
        let ids = |key: &str| -> Vec<String> {
            catalogue[key]
                .as_array()
                .unwrap()
                .iter()
                .map(|row| row["id"].as_str().unwrap().to_string())
                .collect()
        };
        assert_eq!(ids("plans"), ["free", "starter", "pro", "unlimited"]);
        assert_eq!(ids("credit_packs"), ["boost", "plus", "power"]);
    }
}
