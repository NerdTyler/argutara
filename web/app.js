/* Argutara landing page logic.
 *
 * Identity rules (non-negotiable):
 *  - Only the public npub is ever stored, in localStorage under "argutus_npub",
 *    so the browser build at play/ (same origin) can pick it up.
 *  - An nsec pasted here is used once, locally in this tab, to derive the npub.
 *    It is never stored, never sent over the network, and the field is cleared
 *    immediately after derivation (success or failure).
 *  - Extension signers (window.nostr, NIP-07) are asked only for the public key.
 */
"use strict";

/* ------------------------------------------------------------------ *
 * Bech32 (BIP-173) + secp256k1 x-only public key derivation (BIP-340),
 * implemented from the public specifications so the page needs no
 * third-party script. Pure functions; no network, no storage.
 * ------------------------------------------------------------------ */
var BECH32_CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l";

function bech32Polymod(values) {
  var GEN = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3];
  var chk = 1;
  for (var i = 0; i < values.length; i++) {
    var top = chk >> 25;
    chk = ((chk & 0x1ffffff) << 5) ^ values[i];
    for (var j = 0; j < 5; j++) {
      if ((top >> j) & 1) chk ^= GEN[j];
    }
  }
  return chk;
}

function bech32HrpExpand(hrp) {
  var out = [];
  var i;
  for (i = 0; i < hrp.length; i++) out.push(hrp.charCodeAt(i) >> 5);
  out.push(0);
  for (i = 0; i < hrp.length; i++) out.push(hrp.charCodeAt(i) & 31);
  return out;
}

function convertBits(data, fromBits, toBits, pad) {
  var acc = 0, bits = 0, out = [], maxv = (1 << toBits) - 1;
  for (var i = 0; i < data.length; i++) {
    var v = data[i];
    if (v < 0 || (v >> fromBits) !== 0) return null;
    acc = (acc << fromBits) | v;
    bits += fromBits;
    while (bits >= toBits) {
      bits -= toBits;
      out.push((acc >> bits) & maxv);
    }
  }
  if (pad) {
    if (bits > 0) out.push((acc << (toBits - bits)) & maxv);
  } else if (bits >= fromBits || ((acc << (toBits - bits)) & maxv) !== 0) {
    return null;
  }
  return out;
}

/* Decode a bech32 string; returns {hrp, bytes} or null. Checksum verified. */
function bech32Decode(str) {
  if (typeof str !== "string") return null;
  str = str.trim().toLowerCase();
  var pos = str.lastIndexOf("1");
  if (pos < 1 || pos + 7 > str.length) return null;
  var hrp = str.slice(0, pos);
  var data = [];
  for (var i = pos + 1; i < str.length; i++) {
    var v = BECH32_CHARSET.indexOf(str[i]);
    if (v === -1) return null;
    data.push(v);
  }
  if (bech32Polymod(bech32HrpExpand(hrp).concat(data)) !== 1) return null;
  var bytes = convertBits(data.slice(0, -6), 5, 8, false);
  if (!bytes) return null;
  return { hrp: hrp, bytes: bytes };
}

function bech32Encode(hrp, bytes) {
  var data = convertBits(bytes, 8, 5, true);
  var values = bech32HrpExpand(hrp).concat(data).concat([0, 0, 0, 0, 0, 0]);
  var polymod = bech32Polymod(values) ^ 1;
  var out = hrp + "1";
  var i;
  for (i = 0; i < data.length; i++) out += BECH32_CHARSET[data[i]];
  for (i = 0; i < 6; i++) out += BECH32_CHARSET[(polymod >> (5 * (5 - i))) & 31];
  return out;
}

function hexToBytes(hex) {
  if (!/^[0-9a-fA-F]+$/.test(hex) || hex.length % 2 !== 0) return null;
  var out = [];
  for (var i = 0; i < hex.length; i += 2) out.push(parseInt(hex.substr(i, 2), 16));
  return out;
}

/* secp256k1 point multiplication with BigInt (affine coordinates).
 * One multiplication per login click; speed is irrelevant here. */
function secp256k1XOnlyPubkey(privBytes) {
  var P = BigInt("0xfffffffffffffffffffffffffffffffffffffffffffffffffffffffefffffc2f");
  var N = BigInt("0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141");
  var GX = BigInt("0x79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798");
  var GY = BigInt("0x483ada7726a3c4655da4fbfc0e1108a8fd17b448a68554199c47d08ffb10d4b8");
  var d = BigInt(0);
  for (var i = 0; i < privBytes.length; i++) d = (d << BigInt(8)) | BigInt(privBytes[i]);
  if (d === BigInt(0) || d >= N) return null;

  function mod(a) { var r = a % P; return r < BigInt(0) ? r + P : r; }
  function modInv(a) { /* Fermat: a^(P-2) mod P */
    var e = P - BigInt(2), base = mod(a), result = BigInt(1);
    while (e > BigInt(0)) {
      if (e & BigInt(1)) result = (result * base) % P;
      base = (base * base) % P;
      e >>= BigInt(1);
    }
    return result;
  }
  function add(p, q) {
    if (!p) return q;
    if (!q) return p;
    var lam;
    if (p.x === q.x) {
      if (mod(p.y + q.y) === BigInt(0)) return null;
      lam = mod(BigInt(3) * p.x * p.x * modInv(BigInt(2) * p.y));
    } else {
      lam = mod((q.y - p.y) * modInv(q.x - p.x));
    }
    var x = mod(lam * lam - p.x - q.x);
    return { x: x, y: mod(lam * (p.x - x) - p.y) };
  }

  var result = null, addend = { x: GX, y: GY }, k = d;
  while (k > BigInt(0)) {
    if (k & BigInt(1)) result = add(result, addend);
    addend = add(addend, addend);
    k >>= BigInt(1);
  }
  if (!result) return null;
  var hex = result.x.toString(16);
  while (hex.length < 64) hex = "0" + hex;
  return hexToBytes(hex);
}

/* nsec string -> npub string, entirely locally. Returns null if invalid. */
function npubFromNsec(nsec) {
  var decoded = bech32Decode(nsec);
  if (!decoded || decoded.hrp !== "nsec" || decoded.bytes.length !== 32) return null;
  var pub = secp256k1XOnlyPubkey(decoded.bytes);
  if (!pub) return null;
  return bech32Encode("npub", pub);
}

function isValidNpub(str) {
  var decoded = bech32Decode(str || "");
  return !!decoded && decoded.hrp === "npub" && decoded.bytes.length === 32;
}

function npubFromHexPubkey(hex) {
  var bytes = hexToBytes((hex || "").trim());
  if (!bytes || bytes.length !== 32) return null;
  return bech32Encode("npub", bytes);
}

/* Exported only so the pure functions above can be unit-tested under Node;
   inert in the browser. */
if (typeof module !== "undefined" && module.exports) {
  module.exports = {
    bech32Decode: bech32Decode,
    bech32Encode: bech32Encode,
    npubFromNsec: npubFromNsec,
    isValidNpub: isValidNpub,
    npubFromHexPubkey: npubFromHexPubkey
  };
}

/* ------------------------------------------------------------------ *
 * Page behaviour (browser only)
 * ------------------------------------------------------------------ */
if (typeof document !== "undefined") {
  var NPUB_KEY = "argutus_npub";

  var SPLASHES = [
    "The pines remember.",
    "No creepers. Ever.",
    "Grow your reagents. Mind the Blight.",
    "Tax goes to a treasury, never into the void.",
    "Your key is your account.",
    "Machines or sorcery — same ceiling, different bill.",
    "The Emberdeep is warm this time of year.",
    "Free forever. MIT. No premium, no ads.",
    "Breed the sheepig. Stabilize the line.",
    "Villages pay taxes. So will you."
  ];

  function $(id) { return document.getElementById(id); }

  function setMessage(text, ok) {
    var el = $("login-message");
    el.textContent = text;
    el.className = "login-message " + (ok ? "ok" : "err");
  }

  function refreshSavedIdentity() {
    var npub = null;
    try { npub = window.localStorage.getItem(NPUB_KEY); } catch (e) { /* private mode */ }
    var box = $("saved-identity");
    if (npub && isValidNpub(npub)) {
      $("saved-npub").textContent = npub;
      box.hidden = false;
    } else {
      box.hidden = true;
    }
    return npub;
  }

  function saveNpub(npub, how) {
    if (!isValidNpub(npub)) {
      setMessage("That doesn't look like a valid npub (checksum or length failed). Nothing was saved.", false);
      return false;
    }
    try {
      window.localStorage.setItem(NPUB_KEY, npub);
    } catch (e) {
      setMessage("Your browser refused local storage (private mode?). The npub could not be saved for the game.", false);
      return false;
    }
    refreshSavedIdentity();
    setMessage("Saved " + npub + " (" + how + "). Only this public key is stored; the browser build will pick it up.", true);
    return true;
  }

  function initSplash() {
    var el = $("splash");
    var i = Math.floor(Math.random() * SPLASHES.length);
    el.textContent = SPLASHES[i];
    window.setInterval(function () {
      i = (i + 1) % SPLASHES.length;
      el.textContent = SPLASHES[i];
    }, 6000);
  }

  function initLogin() {
    refreshSavedIdentity();

    $("clear-identity").addEventListener("click", function () {
      try { window.localStorage.removeItem(NPUB_KEY); } catch (e) { /* ignore */ }
      refreshSavedIdentity();
      setMessage("Identity forgotten on this device.", true);
    });

    $("npub-save").addEventListener("click", function () {
      var value = $("npub-input").value.trim().toLowerCase();
      if (saveNpub(value, "pasted npub")) $("npub-input").value = "";
    });

    $("nsec-derive").addEventListener("click", function () {
      var field = $("nsec-input");
      var value = field.value.trim();
      field.value = ""; /* clear first, whatever happens next */
      if (!value) {
        setMessage("Paste an nsec first — or better, use the extension or npub options.", false);
        return;
      }
      var npub = npubFromNsec(value);
      value = null;
      if (!npub) {
        setMessage("That nsec didn't validate (checksum or length). Nothing was stored or sent.", false);
        return;
      }
      saveNpub(npub, "derived locally from your nsec; the nsec itself was discarded");
    });

    var extBtn = $("extension-login");
    var extStatus = $("extension-status");
    function checkExtension() {
      if (window.nostr && typeof window.nostr.getPublicKey === "function") {
        extStatus.textContent = "A Nostr extension signer was detected. Connecting asks it only for your public key.";
        extBtn.disabled = false;
        return true;
      }
      return false;
    }
    if (!checkExtension()) {
      extStatus.textContent = "No Nostr extension detected in this browser. Install a NIP-07 signer extension, or use the npub option below. (Extensions inject after load sometimes — this page re-checks for a few seconds.)";
      var tries = 0;
      var timer = window.setInterval(function () {
        tries++;
        if (checkExtension() || tries >= 10) window.clearInterval(timer);
      }, 500);
    }
    extBtn.addEventListener("click", function () {
      if (!window.nostr) return;
      extBtn.disabled = true;
      window.nostr.getPublicKey().then(function (hex) {
        var npub = npubFromHexPubkey(hex);
        if (npub) saveNpub(npub, "from your extension signer");
        else setMessage("The extension returned something that isn't a 32-byte public key. Nothing was saved.", false);
      }).catch(function () {
        setMessage("The extension declined or errored. Nothing was saved.", false);
      }).then(function () { extBtn.disabled = false; });
    });
  }

  /* Published build manifest: same file the game itself polls for updates
     (see docs/UPDATES.md / docs/WEB.md). Relative to this page so the site
     works under argutus.party/play/ or any mirror. Absence is reported
     honestly; the static version/changelog in the HTML stays as fallback. */
  function initManifest() {
    fetch("version.json", { cache: "no-store" })
      .then(function (r) { if (!r.ok) throw new Error("HTTP " + r.status); return r.json(); })
      .then(function (m) {
        if (!m || !m.version) throw new Error("no version in manifest");
        $("version-label").textContent = "v" + m.version;
        $("changelog-version").textContent = "v" + m.version;
        $("version-status").textContent = "(from the published update manifest)";
        if (m.notes) {
          var notes = $("changelog-notes");
          notes.textContent = "";
          var p = document.createElement("p");
          p.textContent = m.notes;
          notes.appendChild(p);
        }
        var builds = m.builds || {};
        Object.keys(builds).forEach(function (platform) {
          var b = builds[platform] || {};
          var link = document.querySelector('.download-link[data-platform="' + platform + '"]');
          if (link && b.url) link.href = b.url;
          var sha = document.querySelector('[data-sha="' + platform + '"]');
          if (sha && b.sha256) sha.textContent = "SHA-256: " + b.sha256;
        });
        if (m.previous && m.previous.android && m.previous.android.url) {
          $("previous-apk").href = m.previous.android.url;
          if (m.previous.android.version) {
            $("previous-apk-version").textContent = "(v" + m.previous.android.version + ")";
          }
        }
        $("download-status").textContent =
          "Links and SHA-256 hashes above come from the published update manifest — the same one the game checks. Verify a download against its hash if you like; the game does it automatically for updates.";
      })
      .catch(function () {
        $("version-status").textContent =
          "(no published manifest reachable from here yet — showing the version this page shipped with)";
      });
  }

  /* PWA: register the shell service worker; when a new one is waiting,
     show the refresh banner instead of silently swapping under the user. */
  function initServiceWorker() {
    if (!("serviceWorker" in navigator)) return;
    var refreshing = false;
    navigator.serviceWorker.addEventListener("controllerchange", function () {
      if (refreshing) return;
      refreshing = true;
      window.location.reload();
    });
    navigator.serviceWorker.register("sw.js").then(function (reg) {
      function watch(worker) {
        if (!worker) return;
        worker.addEventListener("statechange", function () {
          if (worker.state === "installed" && navigator.serviceWorker.controller) {
            showUpdateBanner(reg);
          }
        });
      }
      if (reg.waiting && navigator.serviceWorker.controller) showUpdateBanner(reg);
      reg.addEventListener("updatefound", function () { watch(reg.installing); });
      /* Long-lived installed app: re-check for a new shell hourly. */
      window.setInterval(function () { reg.update().catch(function () {}); }, 60 * 60 * 1000);
    }).catch(function () { /* offline shell is an enhancement, not a requirement */ });
  }

  function showUpdateBanner(reg) {
    var banner = $("update-banner");
    banner.hidden = false;
    $("update-refresh").onclick = function () {
      banner.hidden = true;
      if (reg.waiting) reg.waiting.postMessage({ type: "SKIP_WAITING" });
      else window.location.reload();
    };
    $("update-dismiss").onclick = function () { banner.hidden = true; };
  }

  function initPlatformHints() {
    var ua = navigator.userAgent || "";
    var isIOS = /iPhone|iPad|iPod/.test(ua) ||
      (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
    if (isIOS) $("ios-hint").hidden = false;
  }

  document.addEventListener("DOMContentLoaded", function () {
    initSplash();
    initLogin();
    initManifest();
    initServiceWorker();
    initPlatformHints();
  });
}
