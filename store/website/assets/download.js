/* Smart store links for Multi Parcels. No dependencies. */
(function (root) {
  var APP_STORE = "https://apps.apple.com/app/id6844902234";
  var PLAY_PACKAGE = "pl.homelabs.multiparcels";

  function isAppleMobile(ua, platform, maxTouchPoints) {
    ua = ua || "";
    if (/iPhone|iPad|iPod/i.test(ua)) return true;
    // iPadOS 13+ can report as Macintosh while still being a touch tablet.
    return platform === "MacIntel" && (maxTouchPoints || 0) > 1;
  }

  function isAndroid(ua) {
    return /Android/i.test(ua || "");
  }

  function detectPlatform(ua, platform, maxTouchPoints) {
    if (isAppleMobile(ua, platform, maxTouchPoints)) return "ios";
    if (isAndroid(ua)) return "android";
    return "other";
  }

  function queryParams(search) {
    var params = {};
    var raw = (search || "").replace(/^\?/, "");
    if (!raw) return params;
    raw.split("&").forEach(function (pair) {
      if (!pair) return;
      var parts = pair.split("=");
      var key = decodeURIComponent(parts[0] || "");
      var value = decodeURIComponent((parts.slice(1).join("=") || "").replace(/\+/g, " "));
      if (key) params[key] = value;
    });
    return params;
  }

  function utmEntries(params) {
    return Object.keys(params).filter(function (key) {
      return key.indexOf("utm_") === 0 && params[key];
    }).sort().map(function (key) {
      return [key, params[key]];
    });
  }

  function appendQuery(url, pairs) {
    if (!pairs.length) return url;
    var glue = url.indexOf("?") >= 0 ? "&" : "?";
    return url + glue + pairs.map(function (pair) {
      return encodeURIComponent(pair[0]) + "=" + encodeURIComponent(pair[1]);
    }).join("&");
  }

  function appStoreUrl(search, base) {
    var params = queryParams(search);
    var pairs = [];
    Object.keys(params).forEach(function (key) {
      pairs.push([key, params[key]]);
    });
    // Apple campaign links use `ct`. `pt` is a provider token, so keep it only when the ad already sent one.
    if (params.utm_campaign && !params.ct) pairs.push(["ct", params.utm_campaign.slice(0, 40)]);
    return appendQuery(base || APP_STORE, pairs);
  }

  function playStoreUrl(search, lang, playPackage) {
    var params = queryParams(search);
    var url = "https://play.google.com/store/apps/details?id=" + encodeURIComponent(playPackage || PLAY_PACKAGE);
    if (lang) url += "&hl=" + encodeURIComponent(lang);
    var utm = utmEntries(params);
    if (utm.length) {
      var referrer = utm.map(function (pair) {
        return pair[0] + "=" + pair[1];
      }).join("&");
      url += "&referrer=" + encodeURIComponent(referrer);
    }
    return url;
  }

  function downloadTarget(options) {
    var platform = detectPlatform(options.ua, options.platform, options.maxTouchPoints);
    var playPublic = !!options.googlePlayPublic;
    if (platform === "ios") {
      return { action: "redirect", platform: platform, url: appStoreUrl(options.search, options.appStoreUrl) };
    }
    if (platform === "android") {
      if (playPublic) {
        return { action: "redirect", platform: platform, url: playStoreUrl(options.search, options.lang, options.playPackage) };
      }
      return { action: "android-soon", platform: platform };
    }
    return { action: "choose", platform: platform };
  }

  function preferredLanguage(languages, available, fallback) {
    var wanted = (languages || []).map(function (code) {
      return String(code || "").toLowerCase().split("-")[0];
    });
    for (var i = 0; i < wanted.length; i++) {
      if (available.indexOf(wanted[i]) >= 0) return wanted[i];
    }
    return fallback;
  }

  var api = {
    detectPlatform: detectPlatform,
    queryParams: queryParams,
    appStoreUrl: appStoreUrl,
    playStoreUrl: playStoreUrl,
    downloadTarget: downloadTarget,
    preferredLanguage: preferredLanguage
  };

  if (typeof module === "object" && module.exports) module.exports = api;
  root.MultiParcelsDownload = api;

  if (typeof document === "undefined") return;

  function ready(fn) {
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", fn);
    else fn();
  }

  ready(function () {
    var page = document.body && document.body.getAttribute("data-download-page");
    if (!page) return;
    var config = root.MULTIPARCELS_SITE || {};
    var target = downloadTarget({
      ua: navigator.userAgent,
      platform: navigator.platform,
      maxTouchPoints: navigator.maxTouchPoints,
      search: location.search,
      lang: document.documentElement.lang,
      googlePlayPublic: config.googlePlayPublic,
      appStoreUrl: config.appStoreUrl,
      playPackage: config.playPackage
    });
    var html = document.documentElement;
    html.classList.remove("boot");
    var playLinks = document.querySelectorAll("a[data-play-link]");
    for (var i = 0; i < playLinks.length; i++) {
      playLinks[i].href = playStoreUrl(location.search, document.documentElement.lang, config.playPackage);
    }
    var appleLinks = document.querySelectorAll("a[data-apple-link]");
    for (var j = 0; j < appleLinks.length; j++) {
      appleLinks[j].href = appStoreUrl(location.search, config.appStoreUrl);
    }
    if (target.action === "redirect") {
      html.classList.add("redirecting", target.platform === "android" ? "redirecting-android" : "redirecting-ios");
      location.replace(target.url);
      return;
    }
    if (page === "root") {
      var available = config.languages || [];
      var fallback = config.defaultLanguage || "en";
      var lang = preferredLanguage(navigator.languages || [navigator.language], available, fallback);
      if (lang && lang !== fallback) {
        location.replace("../" + lang + "/download/" + location.search);
        return;
      }
    }
    html.classList.add(target.action === "android-soon" ? "android-soon" : "choose-store");
    var qr = document.getElementById("download-qr");
    if (qr && root.MultiParcelsQR) {
      var share = (config.siteUrl || location.origin) + "/download/" + location.search;
      qr.innerHTML = root.MultiParcelsQR.svg(share);
    }
  });
})(typeof globalThis !== "undefined" ? globalThis : this);
