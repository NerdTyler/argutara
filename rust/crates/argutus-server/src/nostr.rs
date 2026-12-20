//! Nostr login verification: signed kind-22242 challenge events
//! (NIP-42 style), BIP340 Schnorr via k256, bech32 npub encoding.
//! Mirrors the Godot client's nostr_identity.gd rules exactly.

use serde_json::Value;
use sha2::{Digest, Sha256};

pub fn hex_encode(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn hex_decode(s: &str) -> Option<Vec<u8>> {
    if s.len() % 2 != 0 {
        return None;
    }
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).ok())
        .collect()
}

/// NIP-01 event id: sha256 of the JSON serialization
/// [0, pubkey, created_at, kind, tags, content].
pub fn event_id(event: &Value) -> Option<String> {
    let pubkey = event.get("pubkey")?.as_str()?;
    let created_at = event.get("created_at")?.as_i64()?;
    let kind = event.get("kind")?.as_i64()?;
    let tags = event.get("tags")?.clone();
    let content = event.get("content")?.as_str()?;
    let serialized = serde_json::to_string(&serde_json::json!([
        0, pubkey, created_at, kind, tags, content
    ]))
    .ok()?;
    Some(hex_encode(&Sha256::digest(serialized.as_bytes())))
}

/// Verify a login proof. Returns the authenticated npub on success.
pub fn verify_auth_event(event: &Value, challenge: &str, now_unix: i64) -> Result<String, String> {
    if event.get("kind").and_then(Value::as_i64) != Some(22242) {
        return Err("event kind is not 22242".into());
    }
    let created_at = event
        .get("created_at")
        .and_then(Value::as_i64)
        .ok_or("missing created_at")?;
    if (now_unix - created_at).abs() > 300 {
        return Err("event timestamp outside 300s window".into());
    }
    let challenge_ok = event
        .get("tags")
        .and_then(Value::as_array)
        .map(|tags| {
            tags.iter().any(|tag| {
                tag.as_array()
                    .map(|t| {
                        t.len() >= 2
                            && t[0].as_str() == Some("challenge")
                            && t[1].as_str() == Some(challenge)
                    })
                    .unwrap_or(false)
            })
        })
        .unwrap_or(false);
    if !challenge_ok {
        return Err("challenge tag mismatch".into());
    }
    let pubkey_hex = event
        .get("pubkey")
        .and_then(Value::as_str)
        .ok_or("missing pubkey")?;
    let pubkey = hex_decode(pubkey_hex).filter(|b| b.len() == 32).ok_or("bad pubkey")?;
    let id = event_id(event).ok_or("cannot compute event id")?;
    if event.get("id").and_then(Value::as_str) != Some(id.as_str()) {
        return Err("event id mismatch".into());
    }
    let sig_hex = event.get("sig").and_then(Value::as_str).ok_or("missing sig")?;
    let sig_bytes = hex_decode(sig_hex).filter(|b| b.len() == 64).ok_or("bad sig")?;
    let verifying_key = k256::schnorr::VerifyingKey::from_bytes(&pubkey)
        .map_err(|_| "pubkey not on curve".to_string())?;
    let signature = k256::schnorr::Signature::try_from(sig_bytes.as_slice())
        .map_err(|_| "bad signature encoding".to_string())?;
    let id_bytes = hex_decode(&id).unwrap();
    verifying_key
        .verify_raw(&id_bytes, &signature)
        .map_err(|_| "signature verification failed".to_string())?;
    Ok(npub_from_pubkey(&pubkey))
}

// ---------------------------------------------------------------------------
// Bech32 (BIP-173) npub encoding: hrp "npub", 8->5 bit conversion.
// ---------------------------------------------------------------------------

const BECH32_CHARSET: &[u8] = b"qpzry9x8gf2tvdw0s3jn54khce6mua7l";

fn bech32_polymod(values: &[u8]) -> u32 {
    const GEN: [u32; 5] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3];
    let mut chk: u32 = 1;
    for &v in values {
        let top = chk >> 25;
        chk = ((chk & 0x1ff_ffff) << 5) ^ v as u32;
        for (i, gen) in GEN.iter().enumerate() {
            if (top >> i) & 1 == 1 {
                chk ^= gen;
            }
        }
    }
    chk
}

fn hrp_expand(hrp: &str) -> Vec<u8> {
    let mut out: Vec<u8> = hrp.bytes().map(|b| b >> 5).collect();
    out.push(0);
    out.extend(hrp.bytes().map(|b| b & 31));
    out
}

pub fn npub_from_pubkey(pubkey: &[u8]) -> String {
    // Convert 8-bit bytes to 5-bit groups, padding the tail.
    let mut data: Vec<u8> = Vec::new();
    let mut acc: u32 = 0;
    let mut bits: u32 = 0;
    for &byte in pubkey {
        acc = (acc << 8) | byte as u32;
        bits += 8;
        while bits >= 5 {
            bits -= 5;
            data.push(((acc >> bits) & 31) as u8);
        }
    }
    if bits > 0 {
        data.push(((acc << (5 - bits)) & 31) as u8);
    }
    let mut values = hrp_expand("npub");
    values.extend_from_slice(&data);
    values.extend_from_slice(&[0; 6]);
    let polymod = bech32_polymod(&values) ^ 1;
    let checksum: Vec<u8> = (0..6).map(|i| ((polymod >> (5 * (5 - i))) & 31) as u8).collect();
    let mut out = String::from("npub1");
    for value in data.iter().chain(checksum.iter()) {
        out.push(BECH32_CHARSET[*value as usize] as char);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn npub_known_vector() {
        let pubkey = hex_decode("94a373c892ae07fb05a542905ebd164e9c0cc319e81d1c6fb1dc61b0864d5b73")
            .unwrap();
        assert_eq!(
            npub_from_pubkey(&pubkey),
            "npub1jj3h8jyj4crlkpd9g2g9a0gkf6wqesceaqw3cma3m3smppjdtdesw8he6q"
        );
    }

    fn signed_auth_event(challenge: &str, created_at: i64) -> (Value, String) {
        let secret = [7u8; 32];
        let signing_key = k256::schnorr::SigningKey::from_bytes(&secret).unwrap();
        let pubkey = signing_key.verifying_key().to_bytes();
        let mut event = serde_json::json!({
            "pubkey": hex_encode(&pubkey),
            "created_at": created_at,
            "kind": 22242,
            "tags": [["challenge", challenge], ["relay", "argutus-voxel"]],
            "content": "",
        });
        let id = event_id(&event).unwrap();
        let id_bytes = hex_decode(&id).unwrap();
        let signature = signing_key.sign_raw(&id_bytes, &[0u8; 32]).unwrap();
        event["id"] = Value::String(id);
        event["sig"] = Value::String(hex_encode(&signature.to_bytes()));
        (event, npub_from_pubkey(&pubkey))
    }

    #[test]
    fn auth_event_verifies_and_tampering_fails() {
        let now = 1_800_000_000i64;
        let (event, npub) = signed_auth_event("abc123", now);
        assert_eq!(verify_auth_event(&event, "abc123", now).unwrap(), npub);
        // Wrong challenge.
        assert!(verify_auth_event(&event, "different", now).is_err());
        // Stale timestamp.
        assert!(verify_auth_event(&event, "abc123", now + 301).is_err());
        // Tampered content breaks the id.
        let mut tampered = event.clone();
        tampered["content"] = Value::String("forged".into());
        assert!(verify_auth_event(&tampered, "abc123", now).is_err());
        // Wrong kind.
        let mut wrong_kind = event.clone();
        wrong_kind["kind"] = Value::from(1);
        assert!(verify_auth_event(&wrong_kind, "abc123", now).is_err());
    }
}
