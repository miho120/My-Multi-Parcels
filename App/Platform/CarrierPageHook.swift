import Foundation

/// Skrypt wstrzykiwany do strony śledzenia przewoźnika przed jej własnymi skryptami.
///
/// Niczego na stronie nie zmienia i niczego sam nie wysyła: owija `XMLHttpRequest` i `fetch` tak, żeby aplikacja
/// zobaczyła odpowiedź zapytania, którym strona pobiera dane śledzenia (adres zawierający `marker`), oraz adresy
/// pozostałych zapytań — te trafiają tylko do diagnostyki, gdy danych nie uda się pobrać.
///
/// Test skryptu w prawdziwej przeglądarce: `node tools/test_page_hook.js` (czyta szablon z tego pliku).
enum CarrierPageHook {
    /// Nazwa kanału, którym skrypt przekazuje wiadomości do aplikacji.
    static let handlerName = "parcelCapture"

    /// Skrypt dla jednej strony. `marker` to fragment adresu zapytania o dane śledzenia.
    static func source(marker: String) -> String {
        template.replacingOccurrences(of: "__MARKER__", with: literal(marker))
    }

    /// Napis jako literał JavaScript (literał JSON jest poprawnym literałem JS).
    static func literal(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode(text), let encoded = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return encoded
    }

    // Znaczniki HOOK-BEGIN / HOOK-END wyznaczają treść czytaną przez test.
    // HOOK-BEGIN
    static let template = #"""
    (function () {
      'use strict';
      if (window.__parcelCapture) { return; }
      var bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.parcelCapture;
      if (!bridge) { return; }
      window.__parcelCapture = true;
      var marker = __MARKER__;

      function post(message) {
        try { bridge.postMessage(message); } catch (error) {}
      }
      function absolute(url) {
        try { return new URL(String(url), document.baseURI).href; } catch (error) { return String(url); }
      }
      function report(url, status, body) {
        post({ kind: 'response', url: url, status: Number(status) || 0, body: typeof body === 'string' ? body : '' });
      }
      // Zgłasza zapytanie i mówi, czy to o jego odpowiedź chodzi.
      function watch(url) {
        post({ kind: 'request', url: url });
        return url.indexOf(marker) !== -1;
      }
      function xhrBody(xhr) {
        var type = xhr.responseType;
        if (type === '' || type === 'text') { return Promise.resolve(xhr.responseText); }
        if (type === 'json') { return Promise.resolve(xhr.response == null ? '' : JSON.stringify(xhr.response)); }
        if (type === 'arraybuffer' && xhr.response) { return Promise.resolve(new TextDecoder('utf-8').decode(xhr.response)); }
        if (type === 'blob' && xhr.response) { return xhr.response.text(); }
        return Promise.resolve('');
      }

      var XHR = window.XMLHttpRequest;
      if (XHR && XHR.prototype) {
        var open = XHR.prototype.open;
        var send = XHR.prototype.send;
        XHR.prototype.open = function (method, url) {
          try { this.__parcelCaptureURL = absolute(url); } catch (error) {}
          return open.apply(this, arguments);
        };
        XHR.prototype.send = function () {
          var xhr = this;
          try {
            var url = xhr.__parcelCaptureURL;
            if (url && watch(url)) {
              xhr.addEventListener('loadend', function () {
                var status = xhr.status;
                Promise.resolve()
                  .then(function () { return xhrBody(xhr); })
                  .then(function (body) { report(url, status, body); }, function () { report(url, status, ''); });
              });
            }
          } catch (error) {}
          return send.apply(this, arguments);
        };
      }

      var nativeFetch = window.fetch;
      if (typeof nativeFetch === 'function') {
        window.fetch = function (input) {
          var promise = nativeFetch.apply(this, arguments);
          try {
            var url = absolute(input && typeof input === 'object' && 'url' in input ? input.url : input);
            if (watch(url)) {
              promise.then(function (response) {
                var status = response.status;
                return response.clone().text().then(function (body) { report(url, status, body); });
              }).catch(function () { report(url, 0, ''); });
            }
          } catch (error) {}
          return promise;
        };
      }
    })();
    """#
    // HOOK-END
}
