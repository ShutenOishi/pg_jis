(() => {
  "use strict";

  const id = "G-FLK3ECPMFC";
  const disabled = "ga-disable-" + id;
  const preferenceKey = "pg_jis.analytics.opt-in";
  const pages = new Set(["", "en/", "api/", "en/api/"].map(
    path => "https://shutenoishi.github.io/pg_jis/" + path
  ));
  const canonical = document.head.querySelector('link[rel="canonical"]')?.href;
  const control = document.getElementById("analytics-toggle");
  if (!control || !pages.has(canonical)) return;

  // Never read user inputs. Reject unrecognized locations and referrers
  // before loading any Google code; the page_view only contains the fixed URL.
  function eligiblePage() {
    return (location.href === canonical || location.href === canonical + "index.html") &&
      (!document.referrer || pages.has(document.referrer));
  }

  function readPreference() {
    try { return localStorage.getItem(preferenceKey) === "yes"; }
    catch { return false; }
  }

  let allowed = readPreference();
  let started = false;

  function update() {
    control.setAttribute("aria-pressed", String(allowed));
    window[disabled] = !allowed || !eligiblePage();
    if (window[disabled] || started) return;
    started = true;

    window.dataLayer = window.dataLayer || [];
    function gtag() { window.dataLayer.push(arguments); }
    gtag("consent", "default", {
      analytics_storage: "granted",
      ad_storage: "denied",
      ad_user_data: "denied",
      ad_personalization: "denied"
    });
    gtag("js", new Date());
    gtag("config", id, {
      send_page_view: false,
      allow_google_signals: false,
      allow_ad_personalization_signals: false,
      cookie_domain: "none",
      cookie_path: "/pg_jis/",
      cookie_prefix: "pg_jis",
      cookie_expires: 7776000,
      cookie_update: false,
      page_location: canonical,
      page_referrer: "",
      ignore_referrer: true
    });
    gtag("event", "page_view", {
      send_to: id,
      page_location: canonical,
      page_referrer: "",
      ignore_referrer: true
    });

    const tag = document.createElement("script");
    tag.async = true;
    tag.referrerPolicy = "no-referrer";
    tag.src = "https://www.googletagmanager.com/gtag/js?id=" + id;
    document.head.append(tag);
  }

  control.hidden = false;
  control.addEventListener("click", () => {
    allowed = !allowed;
    try { localStorage.setItem(preferenceKey, allowed ? "yes" : "no"); }
    catch { /* A blocked preference store limits the choice to this page. */ }
    update();
  });
  window.addEventListener("storage", event => {
    if (event.key === preferenceKey || event.key === null) {
      allowed = readPreference();
      update();
    }
  });
  window.addEventListener("hashchange", update);
  window.addEventListener("popstate", update);
  update();
})();
