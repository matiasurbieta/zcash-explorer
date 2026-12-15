// Deferred, on every page. Listeners are delegated and every lookup may find
// nothing. The Phoenix and LiveView scripts load only on session pages, so
// LiveView connects only there.
(function () {
  var root = document.documentElement;
  var darkOS = window.matchMedia("(prefers-color-scheme: dark)");

  // Safari 13 and older have only the old addListener.
  function onChange(query, f) {
    if (query.addEventListener) query.addEventListener("change", f);
    else query.addListener(f);
  }

  function get(key) {
    try {
      return localStorage.getItem(key);
    } catch (e) {
      return null;
    }
  }
  function put(key, value) {
    try {
      if (value) localStorage.setItem(key, value);
      else localStorage.removeItem(key);
    } catch (e) {}
  }
  function say(text) {
    var status = document.querySelector("[data-status]");
    if (status) status.textContent = text;
  }

  // Preferences. theme.js set the theme classes before the first paint.
  function theme() {
    var t = get("color-theme");
    return t === "light" || t === "dark" ? t : "system";
  }
  // legacy.css (Tailwind's class dark mode) needs .dark for System on a dark OS.
  function applyTheme(t) {
    root.classList.toggle("light", t === "light");
    root.classList.toggle("dark", t === "dark" || (t === "system" && darkOS.matches));
  }
  // UTC is what the server printed; Local and Unix rewrite it. Ages tick below.
  // A time[data-date] stays a date under Local.
  function applyTime(format) {
    document.querySelectorAll("time[datetime]:not([data-age])").forEach(function (el) {
      var d = new Date(el.dateTime);
      if (isNaN(d)) return;
      if (el.dataset.utc == null) el.dataset.utc = el.textContent;
      var local = el.hasAttribute("data-date")
        ? d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" })
        : d.toLocaleString();
      el.textContent = format === "local" ? local : format === "unix" ? String(Math.floor(d / 1000)) : el.dataset.utc;
    });
  }
  function applyAdvanced(on) {
    document.querySelectorAll("details[data-advanced]").forEach(function (d) {
      d.open = on;
    });
  }

  var prefs = { theme: theme(), time: get("time-format") || "utc", advanced: get("advanced") === "1" };
  document.querySelectorAll(".prefs input").forEach(function (input) {
    input.checked = input.type === "checkbox" ? prefs.advanced : input.value === prefs[input.name];
  });
  if (prefs.time !== "utc") applyTime(prefs.time);
  if (prefs.advanced) applyAdvanced(true);
  onChange(darkOS, function () {
    applyTheme(theme());
  });

  document.addEventListener("change", function (e) {
    var t = e.target;
    if (!t.closest || !t.closest(".prefs")) return;
    if (t.name === "theme") {
      put("color-theme", t.value === "system" ? null : t.value);
      applyTheme(t.value);
    } else if (t.name === "time") {
      put("time-format", t.value === "utc" ? null : t.value);
      applyTime(t.value);
    } else if (t.name === "advanced") {
      put("advanced", t.checked ? "1" : null);
      applyAdvanced(t.checked);
    }
  });

  // Menus are <details name="menu">; a click outside or Escape closes them.
  function closeMenus(keep, refocus) {
    document.querySelectorAll("details[name=menu][open]").forEach(function (d) {
      if (keep && d.contains(keep)) return;
      if (refocus && d.contains(document.activeElement)) d.querySelector("summary").focus();
      d.open = false;
    });
  }
  // On phones the search field sits in the header panel (a popover). Opened
  // from here, the panel has no invoker for the browser to give focus back
  // to on Escape, so `opener` keeps the bar button that opened it.
  var opener;
  function openSearch() {
    var q = document.getElementById("q");
    if (!q) return false;
    var panel = q.closest("[popover]");
    if (!q.offsetWidth && panel && panel.showPopover) {
      opener = document.querySelector("[data-search]");
      panel.showPopover();
    }
    q.focus();
    return true;
  }

  // A phone turned sideways gets the wide header (app.css, 900 px), which
  // lays the panel out in the row; an open panel would float over it.
  var phone = window.matchMedia("(max-width: 900px)");
  onChange(phone, function () {
    var panel = document.getElementById("hdr-menu");
    if (!phone.matches && panel && panel.hidePopover && panel.matches(":popover-open")) panel.hidePopover();
  });

  document.addEventListener("click", function (e) {
    var t = e.target;
    if (!t.closest) return;
    closeMenus(t, false);
    if (t.closest(".hdr-open")) opener = t.closest(".hdr-open");
    if (t.closest("[data-search]") && openSearch()) e.preventDefault();
    var copy = t.closest("[data-copy]");
    if (copy && navigator.clipboard) {
      // Rejected when the browser refuses (no focus or permission): no mark.
      navigator.clipboard.writeText(copy.dataset.copy).then(function () {
        copy.dataset.copied = "true";
        say("Copied");
        setTimeout(function () {
          copy.dataset.copied = "false";
          say("");
        }, 1200);
      }, function () {});
    }
  });

  document.addEventListener("keydown", function (e) {
    var t = e.target;
    if (e.key === "Escape") {
      closeMenus(null, true);
      var panel = document.getElementById("hdr-menu");
      if (opener && panel && panel.hidePopover && panel.contains(t) && panel.matches(":popover-open")) {
        panel.hidePopover();
        opener.focus();
      }
    }
    if (e.key !== "/" || e.ctrlKey || e.metaKey || e.altKey) return;
    if (/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName) || t.isContentEditable) return;
    if (openSearch()) e.preventDefault();
  });

  // Status strip. Ages count on from the server's data-age, so a device with
  // a wrong clock still shows the right one. A cached copy is older than its
  // data-age says, so per block time the earliest start wins: an age never
  // goes back when the strip is fetched again.
  var born = {};
  function ago(s) {
    if (s < 60) return s + " s";
    if (s < 3600) return Math.floor(s / 60) + " min";
    if (s < 86400) return Math.floor(s / 3600) + " h";
    return Math.floor(s / 86400) + " d";
  }
  // The warning is no live region (its age ticks), so say it once.
  function warn(strip) {
    strip.classList.add("stale");
    say("The node may be behind.");
  }
  function tick() {
    if (document.hidden) return;
    var now = Date.now();
    document.querySelectorAll("time[data-age]").forEach(function (el) {
      var start = now - (Number(el.dataset.age) || 0) * 1000;
      if (born[el.dateTime] === undefined || start < born[el.dateTime]) born[el.dateTime] = start;
      var s = Math.max(0, Math.floor((now - born[el.dateTime]) / 1000));
      if (el.textContent !== ago(s)) el.textContent = ago(s);
      // Past 10 minutes the strip turns into the warning, unless a fetch
      // that may bring a newer tip is under way.
      var strip = el.closest(".strip");
      if (strip && s > 600 && !strip.classList.contains("stale") && !strip.zxLoading) warn(strip);
    });
  }
  // On load, every 30 s while the page shows, and on coming back to it; a
  // stale strip too, so the warning goes once the node catches up.
  function loadStrip() {
    var el = document.querySelector("[data-strip-src]");
    // Replacing the strip would take the focus off a link in it.
    if (!el || el.zxLoading || document.hidden || el.contains(document.activeElement)) return;
    el.zxLoading = true;
    var age = 0;
    // no-store: a copy from the browser cache would set the age back.
    fetch(el.dataset.stripSrc, { credentials: "omit", cache: "no-store" })
      .then(function (r) {
        // A proxy's copy is Age seconds older than its data-age.
        age = Number(r.headers.get("Age")) || 0;
        return r.status === 200 ? r.text() : null;
      })
      .catch(function () {
        return null;
      })
      .then(function (html) {
        el.zxLoading = false;
        if (!html || !el.isConnected) return;
        var t = document.createElement("template");
        t.innerHTML = html;
        var strip = t.content.firstElementChild;
        if (!strip) return;
        strip.querySelectorAll("time[data-age]").forEach(function (time) {
          time.dataset.age = Number(time.dataset.age) + age;
        });
        var wasStale = el.classList.contains("stale");
        var isStale = strip.classList.contains("stale");
        // Not on the first fill: only a change while the page is open.
        if (isStale && !wasStale && el.firstElementChild) warn(strip);
        if (wasStale && !isStale) say("");
        el.replaceWith(strip);
        tick();
      });
  }
  loadStrip();
  setInterval(loadStrip, 30000);
  document.addEventListener("visibilitychange", loadStrip);
  setInterval(tick, 1000);

  if (!window.LiveView || !window.Phoenix) return;
  var hooks = {
    // /vk: keep the container log scrolled to its last line.
    VkContainerLog: {
      updated: function () {
        this.el.scrollTop = this.el.scrollHeight;
      }
    }
  };
  var token = document.querySelector("meta[name='csrf-token']");
  var liveSocket = new LiveView.LiveSocket("/live", Phoenix.Socket, {
    hooks: hooks,
    params: { _csrf_token: token && token.getAttribute("content") }
  });
  liveSocket.connect();
  window.liveSocket = liveSocket;
})();
