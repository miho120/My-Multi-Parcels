
/* QR SVG helper for the download page. Uses qrcode-generator (MIT, Kazuhiko Arase). */
(function (root) {
  var factory = typeof qrcode === "function" ? qrcode : (root.qrcode || null);
  if (!factory && typeof require === "function") {
    try { factory = require("./qrcode-generator.js"); } catch (error) { factory = null; }
  }
  function svg(text) {
    var qr = factory(0, "M");
    qr.addData(text);
    qr.make();
    var count = qr.getModuleCount();
    var quiet = 4;
    var dim = count + quiet * 2;
    var path = "";
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (qr.isDark(y, x)) path += "M" + (x + quiet) + " " + (y + quiet) + "h1v1h-1z";
      }
    }
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + dim + " " + dim + '" role="img" aria-hidden="true" shape-rendering="crispEdges"><rect width="100%" height="100%" fill="#fff"/><path fill="#111" d="' + path + '"/></svg>';
  }
  var api = { svg: svg };
  if (typeof module === "object" && module.exports) module.exports = api;
  root.MultiParcelsQR = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
