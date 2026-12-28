#if !PUBLIC_BUILD
import Foundation
import JavaScriptCore

/// REA browser-core (account01) JavaScriptCore embedding trial.
/// Internal build only, default OFF, shadow mode: records visits and
/// logs suggestions without changing any UI or existing history data.
/// The JS logic is the verbatim account01 bundle in BrowserCoreJS.swift;
/// Swift only bridges io (per-profile slot files) and calls.
@MainActor
final class REABrowserCore {
    struct Suggestion: Equatable {
        var url: String
        var visitCount: Int
        var bookmarked: Bool
        var frecency: Double
    }

    private let context: JSContext
    private let core: JSValue
    let profileID: String

    /// - Parameter directory: per-profile directory holding slot-a/slot-b.
    init?(profileID: String, directory: URL) {
        guard let context = JSContext() else { return nil }
        self.context = context
        self.profileID = profileID
        context.exceptionHandler = { _, exception in
            NSLog("[REA] JS exception: %@", exception?.toString() ?? "unknown")
        }
        let readBlock: @convention(block) (String) -> String? = { name in
            let url = directory.appendingPathComponent(name)
            return (try? Data(contentsOf: url))?.base64EncodedString()
        }
        let writeBlock: @convention(block) (String, String) -> Void = { name, base64 in
            guard let data = Data(base64Encoded: base64) else { return }
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
        context.setObject(readBlock, forKeyedSubscript: "__reaRead" as NSString)
        context.setObject(writeBlock, forKeyedSubscript: "__reaWrite" as NSString)

        // JavaScriptCore has no TextEncoder/TextDecoder; session-store
        // uses them for slot framing. Inject UTF-8 polyfills first.
        context.evaluateScript("""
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
              var m = /^([A-Za-z][A-Za-z0-9+.-]*):([\\s\\S]*)$/.exec(String(input).trim());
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
                      pairs.push([decodeURIComponent(k.replace(/\\+/g, " ")),
                                  decodeURIComponent(v.replace(/\\+/g, " "))]);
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
            set search(v) { this._search = String(v).replace(/^\\?/, ""); }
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
        """)
        context.evaluateScript(REABrowserCoreJS.source)
        context.evaluateScript("""
        var __reaIO = {
          read: function(name) {
            var b = __reaRead(name);
            return b ? Uint8Array.from(atob(b), function(c) { return c.charCodeAt(0); }) : null;
          },
          write: function(name, bytes) {
            var s = "";
            for (var i = 0; i < bytes.length; i += 8192) {
              s += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
            }
            __reaWrite(name, btoa(s));
          }
        };
        """)
        guard let factory = context.objectForKeyedSubscript("REABrowserCore"),
              let browserCore = factory.objectForKeyedSubscript("BrowserCore"),
              let io = context.objectForKeyedSubscript("__reaIO"),
              let core = browserCore.construct(withArguments: [["io": io, "profileId": profileID]])
        else { return nil }
        self.core = core
    }

    @discardableResult
    func recordVisit(url: String, day: Double, type: String = "link") -> Bool {
        let result = core.invokeMethod(
            "recordVisit", withArguments: [url, ["day": day, "type": type]])
        return result?.objectForKeyedSubscript("ok")?.toBool() ?? false
    }

    @discardableResult
    func openTab(url: String) -> Bool {
        let result = core.invokeMethod("openTab", withArguments: [url])
        return result?.objectForKeyedSubscript("ok")?.toBool() ?? false
    }

    func suggest(limit: Int = 10) -> [Suggestion] {
        guard let result = core.invokeMethod("suggest", withArguments: [limit]),
              let rows = result.toArray() as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let url = row["url"] as? String else { return nil }
            return Suggestion(
                url: url,
                visitCount: (row["visitCount"] as? NSNumber)?.intValue ?? 0,
                bookmarked: (row["bookmarked"] as? NSNumber)?.boolValue ?? false,
                frecency: (row["frecency"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    @discardableResult
    func snapshot() -> Int? {
        let result = core.invokeMethod("snapshot", withArguments: [])
        return result?.objectForKeyedSubscript("generation")?.toNumber()?.intValue
    }

    /// Restore decision for a profile without adopting the core:
    /// "offer" / "auto-restore" / "ask-user" / "none" / "profile-mismatch".
    static func restoreDecision(profileID: String, directory: URL) -> String {
        guard let probe = REABrowserCore(profileID: profileID, directory: directory) else {
            return "none"
        }
        let script = """
        REABrowserCore.BrowserCore.restore(
          { io: __reaIO, profileId: \(String(reflecting: profileID)) }).decision
        """
        return probe.context.evaluateScript(script)?.toString() ?? "none"
    }
}
#endif
