#if !PUBLIC_BUILD
import Foundation

enum REACollabCoreJS {
    static let source = #"""
// REA collab-core bundle (account01, verbatim logic; import/export stripped)
// vendor/orset.mjs sha256:31653d197fbe0345e35644f0e50b2e89dc67ae19dd11f460bbc085ea5c01af3f
// vendor/rga.mjs sha256:80dda63d8fad2a389a78f0390753a8dc16fafb8ae3eddb8ba82d48abd7b53ffb
// collab-core.mjs sha256:93bc866054b80ee5101a6669e56d41eb12cce10032403cc2b51dacf1605844b9
var REACollabCore = (() => {
// ---- vendor/orset.mjs ----
// Original minimal implementations for REA study. No third-party code copied.
// NaiveORSet: (element,tag) pairs + tombstone tags (Shapiro et al. 2011 OR-Set).
// ORSWOT: version vector (causal context) + per-element birth dots, no tombstones
// (Bieniusa et al. 2012 optimized OR-Set; Riak riak_dt_orswot / Akka ORSet design).

const dotKey = (actor, counter) => `${actor}\u0000${counter}`;
const parseDot = (k) => { const i = k.lastIndexOf("\u0000"); return [k.slice(0, i), Number(k.slice(i + 1))]; };

class NaiveORSet {
  constructor(actor) { this.actor = actor; this.seq = 0; this.live = new Map(); this.tomb = new Set(); }
  add(e) {
    const tag = dotKey(this.actor, ++this.seq);
    if (!this.live.has(e)) this.live.set(e, new Set());
    this.live.get(e).add(tag); return tag;
  }
  remove(e) { for (const t of this.live.get(e) ?? []) this.tomb.add(t); this.live.delete(e); }
  has(e) { return (this.live.get(e)?.size ?? 0) > 0; }
  elements() { return [...this.live.keys()].filter((e) => this.has(e)).sort(); }
  merge(other) {
    const out = new NaiveORSet(this.actor);
    out.seq = Math.max(this.seq, other.actor === this.actor ? other.seq : 0);
    out.tomb = new Set([...this.tomb, ...other.tomb]);
    for (const src of [this, other]) for (const [e, tags] of src.live) {
      if (!out.live.has(e)) out.live.set(e, new Set());
      for (const t of tags) if (!out.tomb.has(t)) out.live.get(e).add(t);
    }
    for (const [e, tags] of out.live) if (tags.size === 0) out.live.delete(e);
    return out;
  }
  metadataSize() { let n = this.tomb.size; for (const t of this.live.values()) n += t.size; return n; }
}

class ORSWOT {
  // clock: Map actor -> highest counter observed. entries: Map element -> Set of birth dots.
  // Invariant: every birth dot is dominated by clock (counter <= clock[actor]).
  constructor(actor) { this.actor = actor; this.clock = new Map(); this.entries = new Map(); }
  clone(actor = this.actor) {
    const o = new ORSWOT(actor);
    o.clock = new Map(this.clock);
    o.entries = new Map([...this.entries].map(([e, d]) => [e, new Set(d)]));
    return o;
  }
  add(e) {
    const c = (this.clock.get(this.actor) ?? 0) + 1;
    this.clock.set(this.actor, c);
    // New dot causally supersedes every dot this replica has observed for e,
    // so keeping only it is safe locally; concurrent dots arrive via merge.
    this.entries.set(e, new Set([dotKey(this.actor, c)]));
    return dotKey(this.actor, c);
  }
  remove(e) { this.entries.delete(e); } // no tombstone: clock already dominates observed dots
  has(e) { return this.entries.has(e); }
  elements() { return [...this.entries.keys()].sort(); }
  static dominates(clock, dot) { const [a, c] = parseDot(dot); return (clock.get(a) ?? 0) >= c; }
  merge(other) {
    const out = new ORSWOT(this.actor);
    for (const src of [this, other]) for (const [a, c] of src.clock)
      out.clock.set(a, Math.max(out.clock.get(a) ?? 0, c));
    const elems = new Set([...this.entries.keys(), ...other.entries.keys()]);
    for (const e of elems) {
      const a = this.entries.get(e) ?? new Set(), b = other.entries.get(e) ?? new Set();
      // Canonical rule: keep dots present in both, plus dots present in only
      // one side whose absence on the other side is "not yet seen" (other
      // clock does not dominate the dot). A plain union when both sides hold
      // the element keeps dots the other side already removed-and-readded
      // past, so metadata depends on merge order (found by test 8).
      let dots = new Set([
        ...[...a].filter((d) => b.has(d) || !ORSWOT.dominates(other.clock, d)),
        ...[...b].filter((d) => a.has(d) || !ORSWOT.dominates(this.clock, d)),
      ]);
      // Prune same-actor dominated dots (keep max counter per actor): a later
      // add by the same actor causally covers its earlier adds.
      const best = new Map();
      for (const d of dots) { const [actor, c] = parseDot(d); if (c > (best.get(actor) ?? 0)) best.set(actor, c); }
      dots = new Set([...best].map(([actor, c]) => dotKey(actor, c)));
      if (dots.size) out.entries.set(e, dots);
    }
    return out;
  }
  metadataSize() { let n = this.clock.size; for (const d of this.entries.values()) n += d.size; return n; }
  serialize() {
    return JSON.stringify({
      clock: [...this.clock].sort(),
      entries: [...this.entries].map(([e, d]) => [e, [...d].sort()]).sort(),
    });
  }
}

// ---- vendor/rga.mjs ----
// RGA (Replicated Growable Array) — original minimal implementation.
// State = grow-only set of nodes {id:[counter,replica], parent:id|null, value}
//       + grow-only tombstone set. Merge = union (join-semilattice).
// Read = DFS pre-order from root; siblings in decreasing id order.
// Ops whose parent is unknown are buffered until the parent arrives,
// so delivery need not be causal-ordered (only eventually complete).
const key = id => id === null ? '' : `${id[0]}@${id[1]}`;
const cmpId = (a, b) => a[0] !== b[0] ? a[0] - b[0] : (a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0);

class RGA {
  constructor(replica) {
    this.replica = replica;
    this.counter = 0;
    this.nodes = new Map();      // key -> {id,parent,value}
    this.tomb = new Set();       // keys
    this.pending = [];           // buffered insert ops
  }
  // Local insert after parentId (null = head). Returns the op for broadcast.
  insertAfter(parentId, value) {
    const op = { type: 'ins', id: [++this.counter, this.replica], parent: parentId, value };
    this.apply(op);
    return op;
  }
  delete(id) {
    const op = { type: 'del', id };
    this.apply(op);
    return op;
  }
  apply(op) {
    if (op.type === 'del') { this.tomb.add(key(op.id)); return true; }
    if (this.nodes.has(key(op.id))) return true;               // idempotent
    if (op.parent !== null && !this.nodes.has(key(op.parent))) {
      if (!this.pending.some(p => key(p.id) === key(op.id))) this.pending.push(op);
      return false;                                            // buffered
    }
    this.nodes.set(key(op.id), { id: op.id, parent: op.parent, value: op.value });
    if (op.id[0] > this.counter && op.id[1] === this.replica) this.counter = op.id[0];
    // Drain buffered ops that became applicable.
    let progressed = true;
    while (progressed) {
      progressed = false;
      this.pending = this.pending.filter(p => {
        if (p.parent === null || this.nodes.has(key(p.parent))) {
          if (!this.nodes.has(key(p.id)))
            this.nodes.set(key(p.id), { id: p.id, parent: p.parent, value: p.value });
          progressed = true; return false;
        }
        return true;
      });
    }
    return true;
  }
  // State-based merge: union of nodes and tombstones.
  merge(other) {
    for (const n of other.nodes.values())
      this.apply({ type: 'ins', id: n.id, parent: n.parent, value: n.value });
    for (const t of other.tomb) this.tomb.add(t);
    return this;
  }
  // Visible sequence via DFS pre-order, siblings newest-first.
  read() {
    const children = new Map();
    for (const n of this.nodes.values()) {
      const pk = key(n.parent);
      if (!children.has(pk)) children.set(pk, []);
      children.get(pk).push(n);
    }
    for (const list of children.values()) list.sort((a, b) => cmpId(b.id, a.id));
    const out = [];
    const walk = pk => {
      for (const n of children.get(pk) ?? []) {
        if (!this.tomb.has(key(n.id))) out.push({ id: n.id, value: n.value });
        walk(key(n.id));   // children of a tombstone stay in place
      }
    };
    walk('');
    return out;
  }
  values() { return this.read().map(e => e.value); }
}

// ---- collab-core.mjs ----
// collab-core: ORSWOT (membership) + RGA (order) integration.
// REA-20261226-1600-account01. Vendor files are verbatim copies of the
// original minimal implementations from REA-20261223-2157 (orset) and
// REA-20261224-0800 (rga); no third-party code.
//
// Model: a shared ordered list (tabs / bookmarks) edited concurrently.
//   membership: ORSWOT over stable item ids (add-wins, no tombstones)
//   order:      RGA nodes whose value is the item id
//   visible:    RGA DFS order, filtered to members, first occurrence wins
// Neither component alone knows about the other; every rule below exists
// because the composition, not the parts, creates the hazard.



const nodeKey = (id) => `${id[0]}@${id[1]}`;

class CollabList {
  constructor(replica) {
    if (typeof replica !== 'string' || replica === '') throw new TypeError('replica id required');
    this.replica = replica;
    this.set = new ORSWOT(replica);
    this.rga = new RGA(replica);
  }

  // All RGA node ids (live or tombstoned) currently carrying this item.
  #nodesOf(item) {
    const out = [];
    for (const n of this.rga.nodes.values()) if (n.value === item) out.push(n.id);
    return out;
  }

  // Anchor node for "insert after item": the first node of that item in
  // DFS order, even if the item was removed (tombstones stay valid
  // anchors in RGA). Unknown item is a caller error, not a head insert:
  // silently falling back to head would reorder user data on a typo.
  #anchor(afterItem) {
    if (afterItem === null) return null;
    for (const n of this.rga.read()) if (n.value === afterItem) return n.id;
    const known = this.#nodesOf(afterItem);
    if (known.length) return known[0];
    throw new RangeError(`unknown anchor item: ${afterItem}`);
  }

  // Add (or re-add) an item after `afterItem` (null = head).
  // Re-adding a removed item must tombstone its old RGA nodes first:
  // otherwise the stale node is the first occurrence in DFS order and
  // the requested new position is silently ignored (finding F1).
  // Adding an already-visible item only refreshes the membership dot.
  add(item, afterItem = null) {
    if (typeof item !== 'string' || item === '') throw new TypeError('item id required');
    const anchor = this.#anchor(afterItem);
    const wasMember = this.set.has(item);
    this.set.add(item);
    if (wasMember && this.#nodesOf(item).some((id) => !this.rga.tomb.has(nodeKey(id)))) return;
    for (const id of this.#nodesOf(item)) this.rga.delete(id);
    this.rga.insertAfter(anchor, item);
  }

  // Remove touches membership only. The RGA node stays as an anchor for
  // items inserted after it, and a concurrent re-add (add-wins) revives
  // the item at its old position unless the re-adder tombstoned it (F1).
  remove(item) { this.set.remove(item); }

  // Move = tombstone every known node of the item + insert a fresh node.
  // Membership is deliberately untouched: a move must not resurrect an
  // item another replica concurrently removed, so remove beats move
  // while re-add beats remove (finding F2). Implementing move as
  // remove+add would flip that and lose deletions.
  move(item, afterItem = null) {
    if (!this.set.has(item)) throw new RangeError(`cannot move non-member: ${item}`);
    if (item === afterItem) return;
    const anchor = this.#anchor(afterItem);
    for (const id of this.#nodesOf(item)) this.rga.delete(id);
    this.rga.insertAfter(anchor, item);
  }

  has(item) { return this.set.has(item); }

  // Visible list. Concurrent adds/moves of the same item create several
  // live RGA nodes for one membership entry; DFS order is deterministic
  // on every replica, so first-occurrence dedup converges (finding F3).
  // The suppressed nodes are not garbage: if the winning node is later
  // tombstoned by a move that only knew about it, a suppressed node can
  // become the visible one. move() tombstones all *known* nodes, so this
  // needs a node the mover had not yet received.
  visible() {
    const seen = new Set();
    const out = [];
    for (const n of this.rga.read()) {
      if (!this.set.has(n.value) || seen.has(n.value)) continue;
      seen.add(n.value);
      out.push(n.value);
    }
    return out;
  }

  // Members whose order node has not arrived yet (membership merged
  // before the RGA insert, or the insert is buffered in pending).
  // They are members but not visible; callers must not treat
  // visible() as the membership set during partial sync (finding F4).
  orphans() {
    const placed = new Set(this.rga.read().map((n) => n.value));
    return this.set.elements().filter((e) => !placed.has(e));
  }

  // Merge is asymmetric in the parts: ORSWOT.merge returns a new set,
  // RGA.merge mutates. RGA.merge also transfers only applied nodes, so
  // the other replica's buffered (pending) inserts would be lost when
  // this replica already has their parent; forward them explicitly
  // (finding F5).
  merge(other) {
    this.set = this.set.merge(other.set);
    this.rga.merge(other.rga);
    for (const op of other.rga.pending) this.rga.apply(op);
    return this;
  }

  stats() {
    return {
      members: this.set.elements().length,
      visible: this.visible().length,
      orphans: this.orphans().length,
      nodes: this.rga.nodes.size,
      tombstones: this.rga.tomb.size,
      pending: this.rga.pending.length,
      setMetadata: this.set.metadataSize(),
    };
  }

  snapshot() {
    return JSON.stringify({
      v: 1,
      set: JSON.parse(this.set.serialize()),
      rga: {
        counter: this.rga.counter,
        nodes: [...this.rga.nodes.values()].map((n) => ({ id: n.id, parent: n.parent, value: n.value })),
        tomb: [...this.rga.tomb],
        pending: this.rga.pending,
      },
    });
  }

  // Restore with cross-validation. A valid RGA state only contains nodes
  // whose parent is known (unknown-parent inserts stay pending), so a
  // node pointing at a missing parent means a corrupt/truncated
  // snapshot and must fail loudly instead of serving a partial list.
  // Orphan members are legitimate partial-sync state and are kept.
  static restore(replica, snap) {
    const data = JSON.parse(snap);
    if (data.v !== 1) throw new Error(`unsupported snapshot version: ${data.v}`);
    const out = new CollabList(replica);
    out.set.clock = new Map(data.set.clock);
    out.set.entries = new Map(data.set.entries.map(([e, d]) => [e, new Set(d)]));
    const keys = new Set();
    for (const n of data.rga.nodes) {
      const k = nodeKey(n.id);
      if (keys.has(k)) throw new Error(`duplicate node in snapshot: ${k}`);
      keys.add(k);
    }
    for (const n of data.rga.nodes) {
      if (n.parent !== null && !keys.has(nodeKey(n.parent)))
        throw new Error(`snapshot node ${nodeKey(n.id)} has missing parent`);
      out.rga.nodes.set(nodeKey(n.id), { id: n.id, parent: n.parent, value: n.value });
    }
    out.rga.tomb = new Set(data.rga.tomb);
    out.rga.pending = data.rga.pending ?? [];
    out.rga.counter = data.rga.counter;
    // A restored replica must never reuse its own node ids.
    for (const n of out.rga.nodes.values())
      if (n.id[1] === replica && n.id[0] > out.rga.counter) out.rga.counter = n.id[0];
    return out;
  }
}

return { CollabList };
})();
"""#
}
#endif
