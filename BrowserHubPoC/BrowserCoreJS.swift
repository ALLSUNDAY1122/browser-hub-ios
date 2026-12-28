#if !PUBLIC_BUILD
import Foundation

/// REA browser-core bundle (generated verbatim from rea-research-lab
/// rea/2026-12-25/1757-account01; see hashes in the bundle header).
/// Embedded as a Swift string so the public build excludes it entirely.
enum REABrowserCoreJS {
    static let source = #"""
// REA browser-core bundle. Generated from rea-research-lab rea/2026-12-25/1757-account01.
// Sources:
// vendor/urlnorm.mjs sha256:cbe133233a344fcd952bb02b0aa677e13a34ba4d316cc4413595bc647c9f13ce
// vendor/frecency.mjs sha256:188057c832349c46632e3c170d545749028a4f888ac5faa0226a65ba34fcc280
// vendor/session-store.mjs sha256:8034e437c0adb3aa6740944e152df27507a63c169b19cd102dd6ce5293db034d
// browser-core.mjs sha256:e8204ffdd9e4fee909ba268458ff8ac13732bed79f277e04880b1810f321614d
var REABrowserCore = (() => {
// ---- vendor/urlnorm.mjs (verbatim except import/export removal) ----
// urlnorm.mjs — original tiered URL normalization for bookmark/tab dedup.
// Basis: WHATWG URL Standard (parsing/serialization) + RFC 3986 §6
// normalization ladder. No third-party code; uses the platform URL parser
// for the parts the spec defines (scheme/host case, IDNA/punycode,
// default-port elision, dot-segment removal).
//
// Design: normalization is a ladder, not a boolean. Each tier merges more
// URLs and risks more false merges, so the tier is explicit at call sites:
//   "strict" — WHATWG parse+serialize only. Safe identity.
//   "dedup"  — strict + fragment drop + query sort + unreserved
//              percent-decoding + hex-case canonicalization.
//              For duplicate *candidates* (human/UX confirms), not identity.
// Deliberately NOT done at any tier: www-stripping, http<->https merging,
// trailing-slash merging, tracking-parameter stripping by default
// (opt-in only) — each is a product decision with false-merge cases
// demonstrated in the tests/experiment.

const UNRESERVED = new Set(
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~",
);
const TRACKING_PARAMS = new Set([
  "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
  "gclid", "fbclid", "msclkid", "mc_cid", "mc_eid", "igshid",
]);

// Decode %XX only when the byte is an unreserved ASCII char (RFC 3986
// §6.2.2.2); uppercase the hex of every remaining escape (§6.2.2.1).
// Reserved bytes (e.g. %2F "/") stay encoded: decoding them changes
// path segmentation and is a classic false-merge / traversal bug.
function normalizePercent(s) {
  return s.replace(/%([0-9a-fA-F]{2})/g, (m, hex) => {
    const ch = String.fromCharCode(parseInt(hex, 16));
    return UNRESERVED.has(ch) ? ch : "%" + hex.toUpperCase();
  });
}

function normalizeUrl(input, { tier = "dedup", stripTracking = false } = {}) {
  let u;
  try {
    u = new URL(input);
  } catch {
    return null; // unparseable: caller quarantines, never guesses
  }
  if (u.protocol !== "http:" && u.protocol !== "https:") {
    // Non-web schemes (about:, chrome:, file:, data:) have no shared
    // normalization semantics; return strict serialization only.
    return tier === "strict" ? u.href : null;
  }
  if (tier === "strict") return u.href;

  u.hash = ""; // fragment is client-side; but see SPA-route caveat in README
  u.pathname = normalizePercent(u.pathname);

  const pairs = [...u.searchParams.entries()]
    .filter(([k]) => !(stripTracking && TRACKING_PARAMS.has(k.toLowerCase())))
    // Stable sort by (key, value): query order is insignificant for most
    // servers, but NOT for signed URLs — hence dedup tier, not strict.
    .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0));
  u.search = "";
  for (const [k, v] of pairs) u.searchParams.append(k, v);
  return u.href;
}

// Duplicate-candidate key: length-prefixed profile encoding, fixing the
// separator-injection collision found in Stage 6 verification
// (profile "a\nb" + url vs profile "a" + url "b\n...").
function dedupKey(profileId, input, opts) {
  const n = normalizeUrl(input, opts);
  if (n === null || profileId == null) return null;
  return `${profileId.length}:${profileId}|${n}`;
}

function groupDuplicates(rows, opts) {
  const groups = new Map();
  let quarantined = 0;
  for (const r of rows) {
    const k = dedupKey(r.profile, r.url, opts);
    if (k === null) { quarantined++; continue; }
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(r);
  }
  return {
    groups: [...groups.values()].filter((g) => g.length > 1),
    distinct: groups.size,
    quarantined,
  };
}

// ---- vendor/frecency.mjs (verbatim except import/export removal) ----
// Original minimal implementation of the design pattern documented for
// Firefox Places frecency (Firefox 147+ double-exponential-decay form),
// written from the public specification only. No third-party code used.
// Weights are parameters: the public doc names the prefs but (as read
// 2026-12-24) does not publish their default values, so the defaults
// below are illustrative powers of two, NOT claimed Firefox defaults.

const LAMBDA = Math.LN2 / 30; // 30-day half-life, per spec

const DEFAULT_WEIGHTS = { veryHigh: 8, high: 4, medium: 2, low: 1 };

// Visit type -> base bucket; an "interesting" interaction promotes one
// bucket, except redirect/frame/reload which stay low (per spec flow).
function bucketOf(visit) {
  switch (visit.type) {
    case "typed":
    case "bookmark":
      return visit.interesting ? "veryHigh" : "high";
    case "link":
    case "download":
      return visit.interesting ? "high" : "medium";
    case "redirect":
    case "frame":
    case "reload":
      return "low";
    default:
      return "medium";
  }
}

// Interesting = long view, or moderate view with many keypresses.
function isInteresting(interaction, cfg = {}) {
  const { viewTimeSeconds = 30, viewTimeIfManyKeypressesSeconds = 10, manyKeypresses = 20 } = cfg;
  return interaction.viewSeconds >= viewTimeSeconds ||
    (interaction.viewSeconds >= viewTimeIfManyKeypressesSeconds &&
     interaction.keypresses >= manyKeypresses);
}

// Returns the stored frecency value: epoch-day at which the decayed
// score would reach 1. Because decay is exponential with a common rate,
// ordering by this stored value equals ordering by score at ANY later
// time -- no daily decay pass over all rows is ever needed.
// visits: [{day, type, interesting}] (day = days from epoch, fractional ok)
// opts: {weights, sampleLimit, visitCount, bookmarkDay}
function frecency(visits, opts = {}) {
  const weights = opts.weights ?? DEFAULT_WEIGHTS;
  const sampleLimit = opts.sampleLimit ?? 10;
  if (!visits || visits.length === 0) {
    if (opts.bookmarkDay == null) return 0;
    // Unvisited bookmark: single pseudo-visit in the high bucket.
    return opts.bookmarkDay + Math.log(weights.high) / LAMBDA;
  }
  const sorted = [...visits].sort((a, b) => b.day - a.day);
  const tRef = sorted[0].day;
  const sample = sorted.slice(0, sampleLimit);
  const visitCount = opts.visitCount ?? visits.length;
  let sum = 0;
  for (const v of sample) {
    sum += weights[bucketOf(v)] * Math.exp(-LAMBDA * (tRef - v.day));
  }
  const score = (sum / sample.length) * visitCount;
  if (score <= 0) return 0;
  return tRef + Math.log(score) / LAMBDA;
}

// Decayed score implied by a stored frecency value at a given day.
function scoreAt(storedFrecency, day) {
  if (storedFrecency === 0) return 0;
  return Math.exp(LAMBDA * (storedFrecency - day));
}

function rankByFrecency(pages) {
  return [...pages].sort((a, b) => b.frecency - a.frecency);
}

// --- Legacy (pre-147) form, for comparison only ---------------------
// Age buckets 4/14/31/90 days -> weights 100/70/50/30, else 10;
// score depends on WHEN it is calculated and jumps at bucket edges,
// and every row had to be multiplied by 0.975 daily (28-day half-life).
function legacyBucketWeight(ageDays) {
  if (ageDays <= 4) return 100;
  if (ageDays <= 14) return 70;
  if (ageDays <= 31) return 50;
  if (ageDays <= 90) return 30;
  return 10;
}
function legacyScore(visits, nowDay, bonus = 100) {
  if (!visits.length) return 0;
  const sample = [...visits].sort((a, b) => b.day - a.day).slice(0, 10);
  const sum = sample.reduce((s, v) => s + legacyBucketWeight(nowDay - v.day) * (bonus / 100), 0);
  return (sum / sample.length) * visits.length;
}

// --- Adaptive input history (same doc) ------------------------------
// use_count <- use_count*0.9 + 1 (asymptote 10); daily decay *0.975;
// entries below 0.975^90 ~= 0.1 are pruned (unused ~90 days).
function adaptivePick(useCount) { return useCount * 0.9 + 1; }
function adaptiveDecay(useCount, days = 1) { return useCount * Math.pow(0.975, days); }
function adaptiveRank(useCount, exactMatch) {
  return Math.round(useCount * (1 + (exactMatch ? 1 : 0)) * 10) / 10;
}
const ADAPTIVE_PRUNE_BELOW = Math.pow(0.975, 90);

// ---- vendor/session-store.mjs (verbatim except import/export removal) ----
// REA-20261224-1200-account01: generational session snapshot store (original minimal impl)
// Pattern distilled from public descriptions of Firefox Session Restore /
// Chromium Sessions rotation. No third-party code copied.
//
// Core invariants:
//  1. Never overwrite the newest valid snapshot: writes go to the other slot.
//  2. A slot is valid only if magic + length + CRC32 + JSON all check out,
//     so a torn (partial) write is detectable and simply ignored.
//  3. Recovery = highest-generation valid slot; generation is monotonic
//     across restarts because it is derived from the slots themselves.
//  4. Retention caps (back-history, closed tabs, forget-after) bound size
//     before serialization, not after.
//  5. A crash-loop guard stops offering restore after N resumed crashes.

// ---- CRC32 (IEEE, table-driven) ----
const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();
function crc32(bytes) {
  let c = 0xffffffff;
  for (const b of bytes) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

// ---- Slot framing: "SES1" | gen u32le | len u32le | crc32 u32le | payload ----
const MAGIC = [0x53, 0x45, 0x53, 0x31]; // SES1
const HEADER = 16;
function encodeSlot(generation, payloadObj) {
  const payload = new TextEncoder().encode(JSON.stringify(payloadObj));
  const out = new Uint8Array(HEADER + payload.length);
  out.set(MAGIC, 0);
  const dv = new DataView(out.buffer);
  dv.setUint32(4, generation >>> 0, true);
  dv.setUint32(8, payload.length, true);
  dv.setUint32(12, crc32(payload), true);
  out.set(payload, HEADER);
  return out;
}
function decodeSlot(bytes) {
  if (!bytes || bytes.length < HEADER) return null;
  for (let i = 0; i < 4; i++) if (bytes[i] !== MAGIC[i]) return null;
  const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const generation = dv.getUint32(4, true);
  const len = dv.getUint32(8, true);
  const crc = dv.getUint32(12, true);
  if (bytes.length !== HEADER + len) return null; // torn or trailing garbage
  const payload = bytes.subarray(HEADER);
  if (crc32(payload) !== crc) return null;
  try {
    return { generation, data: JSON.parse(new TextDecoder().decode(payload)) };
  } catch {
    return null;
  }
}

// ---- Retention pruning (applied before save) ----
function pruneSession(session, opts = {}) {
  const {
    maxSerializeBack = 10,
    maxSerializeForward = 10,
    maxTabsUndo = 25,
    forgetClosedAfterMs = 14 * 24 * 3600 * 1000,
    now = Date.now(),
  } = opts;
  const pruneTab = (tab) => {
    const history = Array.isArray(tab.history) ? tab.history : [];
    const idx = Math.min(tab.index ?? history.length - 1, history.length - 1);
    const from = Math.max(0, idx - maxSerializeBack);
    const to = Math.min(history.length, idx + 1 + maxSerializeForward);
    return { ...tab, history: history.slice(from, to), index: idx - from };
  };
  const windows = (session.windows ?? []).map((w) => ({
    ...w,
    tabs: (w.tabs ?? []).map(pruneTab),
  }));
  const closedTabs = (session.closedTabs ?? [])
    .filter((t) => now - (t.closedAt ?? 0) <= forgetClosedAfterMs)
    .slice(-maxTabsUndo)
    .map(pruneTab);
  return { windows, closedTabs };
}

// ---- Two-slot generational store over an injected byte-store ----
// io: { read(name)->Uint8Array|null, write(name, bytes) }  (sync for minimality)
class SessionStore {
  constructor(io, opts = {}) {
    this.io = io;
    this.opts = opts;
    this.slots = ['slot-a', 'slot-b'];
  }
  #scan() {
    return this.slots.map((name) => ({ name, decoded: decodeSlot(this.io.read(name)) }));
  }
  recover() {
    const valid = this.#scan().filter((s) => s.decoded);
    if (!valid.length) return null;
    valid.sort((x, y) => y.decoded.generation - x.decoded.generation);
    return valid[0].decoded; // { generation, data }
  }
  save(session, now = Date.now()) {
    const scanned = this.#scan();
    const valid = scanned.filter((s) => s.decoded);
    const newest = valid.sort((x, y) => y.decoded.generation - x.decoded.generation)[0];
    const generation = newest ? newest.decoded.generation + 1 : 1;
    // Write to a slot that does NOT hold the newest valid snapshot.
    const target = scanned.find((s) => !newest || s.name !== newest.name) ?? scanned[0];
    const data = { ...pruneSession(session, { ...this.opts, now }), savedAt: now };
    this.io.write(target.name, encodeSlot(generation, data));
    return { generation, slot: target.name };
  }
}

// ---- Debounced saver: coalesce bursts, cap write rate, flush on shutdown ----
class DebouncedSaver {
  constructor(store, { intervalMs = 15000, now = () => Date.now() } = {}) {
    this.store = store;
    this.intervalMs = intervalMs;
    this.now = now;
    this.pending = null;
    this.lastWriteAt = -Infinity;
    this.writes = 0;
  }
  markDirty(session) {
    this.pending = session;
    if (this.now() - this.lastWriteAt >= this.intervalMs) this.flush();
  }
  tick() {
    if (this.pending && this.now() - this.lastWriteAt >= this.intervalMs) this.flush();
  }
  flush() {
    if (!this.pending) return null;
    const r = this.store.save(this.pending, this.now());
    this.pending = null;
    this.lastWriteAt = this.now();
    this.writes++;
    return r;
  }
}

// ---- Crash-loop guard (cf. max_resumed_crashes) ----
function restoreDecision({ crashed, resumedCrashes = 0, maxResumedCrashes = 1, hasSnapshot }) {
  if (!hasSnapshot) return 'none';
  if (!crashed) return 'offer'; // clean shutdown: normal "continue where you left off"
  return resumedCrashes > maxResumedCrashes ? 'ask-user' : 'auto-restore';
}

// ---- browser-core.mjs (verbatim except import/export removal) ----
// REA-20261225-1757-account01: browser-core integration layer.
// Connects three existing account01 components (vendor/, verbatim copies):
//   urlnorm       (2026-12-23 1600) tiered URL normalization / dedup keys
//   session-store (2026-12-24 1200) generational snapshot + crash guard
//   frecency      (2026-12-24 1600) double-exponential-decay ranking
// This file is the only new code; it owns the seams between them.
//
// Integration decisions (each pinned by a test):
//  1. Two identities, deliberately different: a TAB keeps strict identity
//     (fragment distinguishes SPA routes), while a PAGE (history/frecency
//     aggregate) uses the dedup tier (fragment/query-order merged).
//  2. Credentials never persist: userinfo is stripped before a URL can
//     reach tabs, pages, or snapshot bytes. urlnorm alone keeps userinfo
//     (WHATWG serialization does), so the seam must redact.
//  3. Profile isolation is enforced at restore, not just at keying: a
//     snapshot written by another profile is refused, so a misrouted
//     slot can never leak tabs/history across profiles.
//  4. Snapshot compaction of visits is lossless for ranking: frecency
//     only samples the newest 10 visits and needs the total count, so
//     storing (newest 10, visitCount) reproduces the exact stored value.
//  5. Non-web URLs (about:, chrome:) are valid tabs but never enter
//     history/suggestions; unparseable URLs are quarantined, not thrown.
//  6. session-store's pruneSession rebuilds the session as exactly
//     {windows, closedTabs}: unknown top-level fields are silently
//     dropped, while extra fields on a window survive. Profile id and
//     pages therefore ride on windows[0] until session-store grows a
//     passthrough (recorded as a component gap, not patched in vendor).




const SAMPLE_LIMIT = 10; // must match frecency()'s default sampleLimit

// Strip userinfo; returns {url, redacted} or null if unparseable.
function redactUrl(input) {
  let u;
  try { u = new URL(input); } catch { return null; }
  const redacted = Boolean(u.username || u.password);
  if (redacted) { u.username = ""; u.password = ""; }
  return { url: u.href, redacted };
}

class BrowserCore {
  constructor({ io, profileId }) {
    if (!profileId) throw new Error("profileId required");
    this.profileId = profileId;
    this.store = new SessionStore(io);
    this.tabs = [];        // [{url}] strict identity, redacted
    this.closedTabs = [];  // [{url, closedAt}]
    this.pages = new Map(); // dedupKey -> {url, visits, visitCount, bookmarkDay}
    this.redactions = 0;
    this.quarantined = 0;
  }

  #pageFor(redactedUrl) {
    const key = dedupKey(this.profileId, redactedUrl);
    if (key === null) return null; // non-web scheme
    let page = this.pages.get(key);
    if (!page) {
      page = { url: normalizeUrl(redactedUrl), visits: [], visitCount: 0, bookmarkDay: null };
      this.pages.set(key, page);
    }
    return page;
  }

  // Returns {ok} / {quarantined:true} / {nonWeb:true}; never throws on bad input.
  recordVisit(input, { day, type = "link", interesting = false } = {}) {
    const r = redactUrl(input);
    if (!r) { this.quarantined++; return { quarantined: true }; }
    if (r.redacted) this.redactions++;
    const page = this.#pageFor(r.url);
    if (!page) return { nonWeb: true };
    page.visits.push({ day, type, interesting });
    page.visitCount++;
    return { ok: true, url: page.url };
  }

  bookmark(input, { day } = {}) {
    const r = redactUrl(input);
    if (!r) { this.quarantined++; return { quarantined: true }; }
    if (r.redacted) this.redactions++;
    const page = this.#pageFor(r.url);
    if (!page) return { nonWeb: true };
    if (page.bookmarkDay == null) page.bookmarkDay = day;
    return { ok: true, url: page.url };
  }

  openTab(input) {
    const r = redactUrl(input);
    if (!r) { this.quarantined++; return { quarantined: true }; }
    if (r.redacted) this.redactions++;
    const strict = normalizeUrl(r.url, { tier: "strict" });
    this.tabs.push({ url: strict });
    return { ok: true, url: strict };
  }

  closeTab(index, nowMs = Date.now()) {
    const [tab] = this.tabs.splice(index, 1);
    if (tab) this.closedTabs.push({ url: tab.url, closedAt: nowMs });
    return tab ?? null;
  }

  // Ranked suggestions. Stored frecency ordering is time-invariant, so
  // no "now" is needed and no decay pass ever runs over pages.
  suggest(limit = 10) {
    const ranked = rankByFrecency([...this.pages.values()].map((p) => ({
      url: p.url,
      visitCount: p.visitCount,
      bookmarked: p.bookmarkDay != null,
      frecency: frecency(p.visits, { visitCount: p.visitCount, bookmarkDay: p.bookmarkDay }),
    })));
    return ranked.slice(0, limit);
  }

  snapshot(nowMs = Date.now()) {
    const session = {
      windows: [{
        tabs: this.tabs.map((t) => ({ history: [t.url], index: 0 })),
        // See decision 6: top-level extras are pruned away by
        // session-store; window-level extras survive.
        profileId: this.profileId,
        // Lossless compaction: newest SAMPLE_LIMIT visits + total count.
        pages: [...this.pages.values()].map((p) => ({
          url: p.url,
          visits: [...p.visits].sort((a, b) => b.day - a.day).slice(0, SAMPLE_LIMIT),
          visitCount: p.visitCount,
          bookmarkDay: p.bookmarkDay,
        })),
      }],
      closedTabs: this.closedTabs.map((t) => ({ history: [t.url], index: 0, closedAt: t.closedAt })),
    };
    return this.store.save(session, nowMs);
  }

  // Returns {decision, core, generation}. decision is restoreDecision()'s
  // verdict, or "profile-mismatch" (core withheld) / "none".
  static restore({ io, profileId, crashed = false, resumedCrashes = 0 }) {
    const store = new SessionStore(io);
    const recovered = store.recover();
    const decision = restoreDecision({
      crashed, resumedCrashes, hasSnapshot: Boolean(recovered),
    });
    if (!recovered) return { decision, core: null, generation: null };
    const data = recovered.data;
    const win = data.windows?.[0] ?? {};
    if (win.profileId !== profileId) {
      return { decision: "profile-mismatch", core: null, generation: recovered.generation };
    }
    const core = new BrowserCore({ io, profileId });
    core.tabs = (data.windows?.[0]?.tabs ?? []).map((t) => ({ url: t.history[t.index ?? 0] }));
    core.closedTabs = (data.closedTabs ?? []).map((t) => ({
      url: t.history[t.index ?? 0], closedAt: t.closedAt,
    }));
    for (const p of win.pages ?? []) {
      const key = dedupKey(profileId, p.url);
      if (key !== null) core.pages.set(key, { ...p });
    }
    return { decision, core, generation: recovered.generation };
  }
}

return { BrowserCore, redactUrl };
})();
"""#
}
#endif
