(() => {
  "use strict";

  const id = "G-FLK3ECPMFC";
  const pages = new Set(["", "en/", "api/", "en/api/"].map(
    path => "https://shutenoishi.github.io/pg_jis/" + path
  ));
  const canonical = document.head.querySelector('link[rel="canonical"]')?.href;
  if (!pages.has(canonical)) return;

  // Keep the reported value independent of the browser URL, referrer and
  // inputs. Each document load reports exactly one canonical page view.
  const page = { page_location: canonical, page_referrer: "", ignore_referrer: true };
  window.dataLayer = window.dataLayer || [];
  function gtag() { window.dataLayer.push(arguments); }
  gtag("consent", "default", {
    ad_storage: "denied",
    ad_user_data: "denied",
    ad_personalization: "denied"
  });
  gtag("js", new Date());
  gtag("set", {
    ...page,
    allow_google_signals: false,
    allow_ad_personalization_signals: false,
    cookie_domain: "none",
    cookie_path: "/pg_jis/",
    cookie_prefix: "pg_jis",
    cookie_expires: 7776000,
    cookie_update: false
  });
  gtag("config", id, { send_page_view: false });
  gtag("event", "page_view", { ...page, send_to: id });

  const tag = document.createElement("script");
  tag.async = true;
  tag.referrerPolicy = "no-referrer";
  tag.src = "https://www.googletagmanager.com/gtag/js?id=" + id;
  document.head.append(tag);
})();
