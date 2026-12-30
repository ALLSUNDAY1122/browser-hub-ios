#if !PUBLIC_BUILD
import Foundation
import JavaScriptCore

/// REA collab-core (account01) JavaScriptCore embedding trial.
/// Internal build only, default OFF, shadow mode: mirrors tab ids into
/// a CollabList and logs the visible order without changing any UI.
/// JS logic is the verbatim account01 bundle in CollabCoreJS.swift.
@MainActor
final class REACollabCore {
    private let context: JSContext
    private let list: JSValue
    let replicaID: String

    init?(replicaID: String) {
        guard let context = JSContext() else { return nil }
        self.context = context
        self.replicaID = replicaID
        context.exceptionHandler = { _, exception in
            NSLog("[REA] collab JS exception: %@", exception?.toString() ?? "unknown")
        }
        // JavaScriptCore has no TextEncoder/TextDecoder, btoa/atob, or
        // URL. collab-core needs none of them, but inject the same
        // polyfills as browser-core so the environment is identical.
        context.evaluateScript(#"""
        if (typeof TextEncoder === "undefined") {
          globalThis.TextEncoder = class {
            encode(str) {
              var utf8 = unescape(encodeURIComponent(str));
              var bytes = new Uint8Array(utf8.length);
              for (var i = 0; i < utf8.length; i++) bytes[i] = utf8.charCodeAt(i);
              return bytes;
            }
          };
        }
        if (typeof btoa === "undefined") {
          var __reaB64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
          globalThis.btoa = function(str) {
            var out = "";
            for (var i = 0; i < str.length; i += 3) {
              var a = str.charCodeAt(i), b = i + 1 < str.length ? str.charCodeAt(i + 1) : 0,
                  c = i + 2 < str.length ? str.charCodeAt(i + 2) : 0;
              out += __reaB64[a >> 2] + __reaB64[((a & 3) << 4) | (b >> 4)] +
                (i + 1 < str.length ? __reaB64[((b & 15) << 2) | (c >> 6)] : "=") +
                (i + 2 < str.length ? __reaB64[c & 63] : "=");
            }
            return out;
          };
          globalThis.atob = function(str) {
            var out = "", buf = 0, bits = 0;
            for (var i = 0; i < str.length; i++) {
              var v = __reaB64.indexOf(str[i]);
              if (v < 0) continue;
              buf = (buf << 6) | v; bits += 6;
              if (bits >= 8) { bits -= 8; out += String.fromCharCode((buf >> bits) & 255); }
            }
            return out;
          };
        }
        if (typeof URL === "undefined") {
          // Minimal WHATWG URL subset used by browser-core/urlnorm:
          // protocol, username/password, host, pathname, search, hash,
          // searchParams.entries/append, href. Throws on unparseable input.
          globalThis.URL = class {
            constructor(input) {
              var m = /^([A-Za-z][A-Za-z0-9+.-]*):([\s\S]*)$/.exec(String(input).trim());
              if (!m) throw new TypeError("Invalid URL");
              this.protocol = m[1].toLowerCase() + ":";
              var rest = m[2];
              this.username = ""; this.password = ""; this.host = "";
              this.pathname = ""; this._search = ""; this._hash = "";
              if (rest.startsWith("//")) {
                rest = rest.slice(2);
                var end = rest.search(/[/?#]/);
                var authority = end < 0 ? rest : rest.slice(0, end);
                rest = end < 0 ? "" : rest.slice(end);
                var at = authority.lastIndexOf("@");
                if (at >= 0) {
                  var ui = authority.slice(0, at);
                  authority = authority.slice(at + 1);
                  var colon = ui.indexOf(":");
                  this.username = colon < 0 ? ui : ui.slice(0, colon);
                  this.password = colon < 0 ? "" : ui.slice(colon + 1);
                }
                if (!authority) throw new TypeError("Invalid URL");
                this.host = authority.toLowerCase();
              }
              var hashAt = rest.indexOf("#");
              if (hashAt >= 0) { this._hash = rest.slice(hashAt + 1); rest = rest.slice(0, hashAt); }
              var qAt = rest.indexOf("?");
              if (qAt >= 0) { this._search = rest.slice(qAt + 1); rest = rest.slice(0, qAt); }
              this.pathname = rest;
              if (this.host && !this.pathname) this.pathname = "/";
              var self = this;
              this.searchParams = {
                entries: function() {
                  var pairs = [];
                  if (self._search) {
                    self._search.split("&").forEach(function(p) {
                      var eq = p.indexOf("=");
                      var k = eq < 0 ? p : p.slice(0, eq);
                      var v = eq < 0 ? "" : p.slice(eq + 1);
                      pairs.push([decodeURIComponent(k.replace(/\+/g, " ")),
                                  decodeURIComponent(v.replace(/\+/g, " "))]);
                    });
                  }
                  return pairs[Symbol.iterator]();
                },
                append: function(k, v) {
                  var pair = encodeURIComponent(k) + "=" + encodeURIComponent(v);
                  self._search = self._search ? self._search + "&" + pair : pair;
                }
              };
            }
            get search() { return this._search ? "?" + this._search : ""; }
            set search(v) { this._search = String(v).replace(/^\?/, ""); }
            get hash() { return this._hash ? "#" + this._hash : ""; }
            set hash(v) { this._hash = String(v).replace(/^#/, ""); }
            get href() {
              var out = this.protocol;
              if (this.host) {
                out += "//";
                if (this.username || this.password) {
                  out += this.username + (this.password ? ":" + this.password : "") + "@";
                }
                out += this.host;
              }
              out += this.pathname;
              if (this._search) out += "?" + this._search;
              if (this._hash) out += "#" + this._hash;
              return out;
            }
          };
        }
        if (typeof TextDecoder === "undefined") {
          globalThis.TextDecoder = class {
            decode(bytes) {
              var s = "";
              for (var i = 0; i < bytes.length; i += 8192) {
                s += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
              }
              return decodeURIComponent(escape(s));
            }
          };
        }
        """#)
        context.evaluateScript(REACollabCoreJS.source)
        guard let factory = context.objectForKeyedSubscript("REACollabCore"),
              let collabList = factory.objectForKeyedSubscript("CollabList"),
              let list = collabList.construct(withArguments: [replicaID])
        else { return nil }
        self.list = list
    }

    func add(item: String, after: String?) {
        if let after {
            _ = list.invokeMethod("add", withArguments: [item, after])
        } else {
            _ = list.invokeMethod("add", withArguments: [item])
        }
    }

    func remove(item: String) {
        _ = list.invokeMethod("remove", withArguments: [item])
    }

    func visible() -> [String] {
        guard let result = list.invokeMethod("visible", withArguments: []),
              let rows = result.toArray() as? [String] else { return [] }
        return rows
    }

    func snapshot() -> String? {
        list.invokeMethod("snapshot", withArguments: [])?.toString()
    }

    /// Restore a snapshot into a new replica; returns visible items,
    /// or nil if the snapshot is corrupt (JS throws).
    static func restoreVisible(replicaID: String, snapshot: String) -> [String]? {
        guard let probe = REACollabCore(replicaID: replicaID) else { return nil }
        let script = """
        REACollabCore.CollabList.restore(
          \(String(reflecting: replicaID)), \(String(reflecting: snapshot))).visible()
        """
        guard let result = probe.context.evaluateScript(script),
              !result.isUndefined,
              let rows = result.toArray() as? [String] else { return nil }
        return rows
    }
}
#endif
