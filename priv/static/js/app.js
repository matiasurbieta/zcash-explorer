// Deferred, on every page. Listeners are delegated and every lookup may find
// nothing. The Phoenix and LiveView scripts load only on session pages, so
// LiveView connects only there.
(function () {
  var root = document.documentElement;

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
  // System sets no class: app.css follows the OS setting itself.
  function applyTheme(t) {
    root.classList.toggle("light", t === "light");
    root.classList.toggle("dark", t === "dark");
  }
  // UTC is what the server printed; Local and Unix rewrite it. Ages tick below.
  // A time[data-date] stays a date under Local, a time[data-clock] a clock.
  // A time[data-day] is the weekday line under a clock: Unix leaves it UTC.
  function applyTime(format) {
    document.querySelectorAll("time[datetime]:not([data-age])").forEach(function (el) {
      var d = new Date(el.dateTime);
      if (isNaN(d)) return;
      if (el.dataset.utc == null) el.dataset.utc = el.textContent;
      var day = el.hasAttribute("data-day");
      var local = el.hasAttribute("data-date")
        ? d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" })
        : day
          ? d.toLocaleDateString(undefined, { weekday: "short", year: "numeric", month: "short", day: "numeric" })
          : el.hasAttribute("data-clock")
            ? d.toLocaleTimeString()
            : d.toLocaleString();
      el.textContent =
        format === "local" ? local : format === "unix" && !day ? String(Math.floor(d / 1000)) : el.dataset.utc;
    });
    // A column's "Time (UTC)" says which one it shows.
    document.querySelectorAll("[data-tz]").forEach(function (el) {
      el.textContent = format === "local" ? "local" : format === "unix" ? "Unix" : "UTC";
    });
  }
  function applyAdvanced(on) {
    document.querySelectorAll("details[data-advanced]").forEach(function (d) {
      d.open = on;
    });
  }

  // Reduce motion: theme.js set html.reduce before the first paint.
  var prefs = {
    theme: theme(),
    time: get("time-format") || "utc",
    advanced: get("advanced") === "1",
    reduce: get("reduce-motion") === "1"
  };
  // The transaction page's "Times in" control is the same Time setting.
  function showTime(format) {
    document.querySelectorAll("input[name=time],input[name=time-in]").forEach(function (input) {
      input.checked = input.value === format;
    });
  }
  document.querySelectorAll(".prefs input").forEach(function (input) {
    input.checked = input.type === "checkbox" ? prefs[input.name] : input.value === prefs[input.name];
  });
  showTime(prefs.time);
  if (prefs.time !== "utc") applyTime(prefs.time);
  if (prefs.advanced) applyAdvanced(true);

  document.addEventListener("change", function (e) {
    var t = e.target;
    if (!t.closest || !(t.closest(".prefs") || t.name === "time-in")) return;
    if (t.name === "theme") {
      put("color-theme", t.value === "system" ? null : t.value);
      applyTheme(t.value);
    } else if (t.name === "time" || t.name === "time-in") {
      prefs.time = t.value;
      put("time-format", t.value === "utc" ? null : t.value);
      applyTime(t.value);
      showTime(t.value);
    } else if (t.name === "advanced") {
      put("advanced", t.checked ? "1" : null);
      applyAdvanced(t.checked);
    } else if (t.name === "reduce") {
      put("reduce-motion", t.checked ? "1" : null);
      root.classList.toggle("reduce", t.checked);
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
  // A phone turned sideways gets the wide header (app.css, from 600 px),
  // which lays the panel out in the row; an open panel would float over it.
  var phone = window.matchMedia("(max-width: 599px)");
  var panel = document.getElementById("hdr-menu");
  if (panel && panel.hidePopover)
    phone.addEventListener("change", function () {
      if (!phone.matches && panel.matches(":popover-open")) panel.hidePopover();
    });

  // Search. What is typed is read here, before anything is sent, with a copy
  // of key/1, shape/1 and lower_bech32/1 from
  // lib/zcash_explorer_web/controllers/search_controller.ex: change both
  // together. test/zcash_explorer_web/search_dialog_test.exs compares the
  // patterns, and scripts/search-classify-check.mjs runs this copy.
  // classify:start
  var KEYS = [
    [/^(zxviews|zxviewtestsapling)/i, "viewing"],
    [/^(zivks|zivktestsapling)/i, "viewing"],
    [/^uview/i, "viewing"],
    [/^uivk/i, "viewing"],
    [/^(uvftest|uvf)(?=1)/i, "viewing"],
    [/^(uvitest|uvi)(?=1)/i, "viewing"],
    [/^(ZiVK|ZiVt)/, "viewing"],
    [/^secret-extended-key-/i, "spending"],
    [/^S[KT](?=[1-9A-HJ-NP-Za-km-z]{50,})/, "spending"],
    [/^[5KL9c](?=[1-9A-HJ-NP-Za-km-z]{50,51}$)/, "spending"]
  ];
  // Keys first, in every word: "viewing" or "spending". Then the shape.
  function classify(q) {
    var words = q.split(/[^0-9A-Za-z-]+/);
    for (var w = 0; w < words.length; w++)
      for (var k = 0; k < KEYS.length; k++) if (KEYS[k][0].test(words[w])) return KEYS[k][1];
    if (/^\d{1,10}$/.test(q)) return "height";
    if (/^[0-9a-fA-F]{64}$/.test(q)) return "hash";
    if (/^(t1|t3|tm|t2)[1-9A-HJ-NP-Za-km-z]{33}$/.test(q) || /^(tex1|textest1)[02-9ac-hj-np-z]+$/.test(q))
      return "transparent";
    if (/^(zs1|ztestsapling1)[02-9ac-hj-np-z]+$/.test(q) || /^z[ct][1-9A-HJ-NP-Za-km-z]{93}$/.test(q))
      return "shielded";
    if (/^(u1|utest1|tu1|tutest1|zu1|zutest1)[02-9ac-hj-np-z]+$/.test(q)) return "unified";
    return "unknown";
  }
  // As the server reads it: trimmed, and a QR code's capitals in lower case.
  function typeOf(q) {
    q = q.trim();
    var qr = q === q.toUpperCase() && /^(ZS|ZTESTSAPLING|U|UTEST|TU|TUTEST|ZU|ZUTEST|TEX|TEXTEST)1[0-9A-Z]+$/.test(q);
    return classify(qr ? q.toLowerCase() : q);
  }
  // classify:end

  // The search dialog (root layout). The focus stays in its field: the arrow
  // keys move aria-activedescendant over the options and Enter opens the
  // marked one. Each type's name and noun come from the [data-fmt] rows.
  var sd = document.getElementById("sd");
  var sq = document.getElementById("sd-q");
  var active = null;
  if (sd)
    sd.querySelectorAll("[role=option]").forEach(function (o, i) {
      if (!o.id) o.id = "sd-o" + i;
    });
  // A live region says its text again each time it is set.
  function text(id, s) {
    var el = document.getElementById(id);
    if (el.textContent !== s) el.textContent = s;
  }
  function short(q) {
    return q.length > 24 ? q.slice(0, 10) + "…" + q.slice(-6) : q;
  }
  function recent() {
    try {
      var list = JSON.parse(get("recent-searches"));
      return Array.isArray(list) ? list : [];
    } catch (e) {
      return [];
    }
  }
  // Kept in this browser, and only what search opens: never a key.
  function remember(q) {
    if (/unknown|viewing|spending/.test(typeOf(q))) return;
    var list = recent().filter(function (x) {
      return x !== q;
    });
    list.unshift(q);
    put("recent-searches", JSON.stringify(list.slice(0, 5)));
  }
  function select(o) {
    if (active) active.setAttribute("aria-selected", "false");
    active = o;
    if (!o) return sq.removeAttribute("aria-activedescendant");
    o.setAttribute("aria-selected", "true");
    sq.setAttribute("aria-activedescendant", o.id);
    o.scrollIntoView({ block: "nearest" });
  }
  function render() {
    var q = sq.value.trim();
    var type = q ? typeOf(q) : "";
    var key = type === "viewing" || type === "spending";
    var row = null;
    sd.querySelectorAll("[data-fmt]").forEach(function (r) {
      if (r.classList.toggle("on", r.dataset.fmt === type)) row = r;
    });
    // The key guard: the alert in place of the options, and no Enter.
    sd.classList.toggle("key", key);
    sq.setAttribute("aria-invalid", key);
    text("sd-type", key ? "Key" : row ? row.querySelector(".tag").textContent : q ? "Not recognized" : "");
    text("sd-alert", key ? "This looks like a " + type + " key. Search does not take keys, and nothing was sent." : "");
    var best = document.getElementById("sd-best");
    best.parentNode.hidden = !row;
    if (row)
      best.firstChild.textContent =
        row.dataset.open + " " + (type === "height" ? "#" + q.replace(/\B(?=(\d{3})+$)/g, ",") : short(q));
    select(row ? best : null);
  }
  function showRecent() {
    var box = document.getElementById("sd-rec");
    box.textContent = "";
    recent().forEach(function (q, i) {
      var row = typeof q === "string" && sd.querySelector('[data-fmt="' + typeOf(q) + '"]');
      if (!row) return;
      var a = document.createElement("a");
      a.className = "opt sd-r";
      a.id = "sd-r" + i;
      a.href = "/search?q=" + encodeURIComponent(q);
      a.setAttribute("role", "option");
      a.setAttribute("aria-selected", "false");
      a.textContent = short(q);
      a.appendChild(row.querySelector(".tag").cloneNode(true));
      box.appendChild(a);
    });
    box.parentNode.hidden = !box.firstChild;
  }
  // Opens the dialog, with `q` typed in it when given. Without <dialog> the
  // header field is the search, as it is without JS.
  function openSearch(q) {
    if (!sd || !sd.showModal) {
      var field = document.getElementById("q");
      if (field) field.focus();
      return !!field;
    }
    if (!sd.open) sd.showModal();
    if (q != null) sq.value = q;
    showRecent();
    render();
    return true;
  }
  document.addEventListener("input", function (e) {
    var t = e.target;
    if (t === sq) render();
    // What is typed or pasted in the header field carries on in the dialog.
    else if (t.id === "q" && sd && sd.showModal) {
      openSearch(t.value);
      t.value = "";
    }
  });
  // Every search form: a key goes to the dialog's guard, not to the server
  // (which refuses it too, for when this did not run).
  document.addEventListener("submit", function (e) {
    var q = e.target.elements.q;
    if (!q || e.target.getAttribute("action") !== "/search" || !sd || !sd.showModal) return;
    var key = /viewing|spending/.test(typeOf(q.value));
    if (key || (q === sq && !q.value.trim())) e.preventDefault();
    else remember(q.value.trim());
    if (key && q !== sq) {
      openSearch(q.value);
      q.value = "";
    }
  });

  document.addEventListener("click", function (e) {
    var t = e.target;
    if (!t.closest) return;
    closeMenus(t, false);
    // The phone Search button and the header field open the dialog.
    if ((t.id === "q" || t.closest("[data-search]")) && openSearch()) e.preventDefault();
    var act = t.closest("[data-sd]");
    // The backdrop is the dialog itself: its form covers all of its box.
    if (t === sd || (act && act.dataset.sd === "close")) sd.close();
    else if (act) {
      if (act.dataset.sd === "forget") put("recent-searches", null);
      else sq.value = "";
      openSearch();
      sq.focus();
    }
    if (t.closest("[data-print]")) window.print();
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

  // Toggletips (6.16) and the marks' Key tooltips show on hover, focus and
  // tap by CSS. Escape hides an open one until the pointer or the focus
  // comes back to it (WCAG 1.4.13). A mark's box starts at the mark's left
  // edge (CSS places it as its table stood before it scrolled sideways), and
  // every box stays 16 px inside the viewport.
  function tipBack(e) {
    var tip = e.target.closest && e.target.closest(".tt");
    if (!tip || tip.contains(e.relatedTarget)) return;
    tip.classList.remove("closed");
    var box = tip.querySelector(".tt-box");
    box.style.marginLeft = "";
    var r = box.getBoundingClientRect();
    var edge = document.documentElement.clientWidth - 16;
    var want = tip.classList.contains("mt") ? tip.getBoundingClientRect().left : r.left;
    var x = Math.max(16, Math.min(want, edge - r.width));
    if (r.width && Math.abs(x - r.left) >= 1) box.style.marginLeft = Math.round(x - r.left) + "px";
  }
  document.addEventListener("mouseover", tipBack);
  document.addEventListener("focusin", tipBack);

  // A field that takes typing: what is typed there is its own (macOS binds
  // Ctrl+K in every text field).
  function typing(el) {
    if (el.isContentEditable || /^(TEXTAREA|SELECT)$/.test(el.tagName)) return true;
    return el.tagName === "INPUT" && !/^(checkbox|radio|button|submit|reset|range|color|file|image)$/.test(el.type);
  }

  var gAt;
  document.addEventListener("keydown", function (e) {
    var t = e.target;
    if (e.key === "Escape") {
      closeMenus(null, true);
      document.querySelectorAll(".tt:hover,.tt:focus-within").forEach(function (tip) {
        tip.classList.add("closed");
      });
    }
    if (t === sq && !e.isComposing) {
      var down = e.key === "ArrowDown";
      if (down || e.key === "ArrowUp") {
        var opts = [].filter.call(sd.querySelectorAll("[role=option]:not([aria-disabled])"), function (o) {
          return o.offsetWidth;
        });
        var i = opts.indexOf(active);
        select(opts[((down ? i + 1 : (i < 0 ? 0 : i) - 1) + opts.length) % opts.length]);
        e.preventDefault();
      } else if (e.key === "Enter" && active && active.type !== "submit") {
        // The best match is the form's submit button: Enter is its own.
        active.click();
        e.preventDefault();
      }
    }
    if (e.altKey || typing(t)) return;
    // "G" then a letter within 1.5 s: the dialog's quick actions.
    var mod = e.ctrlKey || e.metaKey;
    var go = !mod && e.timeStamp - gAt < 1500 && /^[a-z]$/.test(e.key) && sd && sd.querySelector('[data-g="' + e.key + '"]');
    gAt = !mod && e.key === "g" ? e.timeStamp : undefined;
    if (go) location.href = go.href;
    // Cmd+K, Ctrl+K or "/": the search dialog.
    if (!(mod && (e.key === "k" || e.key === "K")) && (e.key !== "/" || mod)) return;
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
        if (prefs.time !== "utc") applyTime(prefs.time);
        tick();
      });
  }
  loadStrip();
  setInterval(loadStrip, 30000);
  document.addEventListener("visibilitychange", loadStrip);
  setInterval(tick, 1000);

  if (!window.LiveView || !window.Phoenix) return;
  // A LiveView patch (Home's band) puts back the server's UTC text and ages.
  document.addEventListener("phx:update", function () {
    if (prefs.time !== "utc") applyTime(prefs.time);
    tick();
  });
  var hooks = {
    // Home's lane: a new block re-inserts every card (the patch moves the
    // keyed nodes), which drops the focus on <body>. Put it back on the same
    // card, or on the Final link once that card has left the window.
    Lane: {
      beforeUpdate: function () {
        var card = document.activeElement && document.activeElement.closest(".lane-blk");
        this.focused = card && this.el.contains(card) ? card.id : null;
      },
      updated: function () {
        if (!this.focused || this.el.contains(document.activeElement)) return;
        var card = document.getElementById(this.focused);
        var link = card ? card.querySelector("a") : document.querySelector(".lane-final a");
        if (link) link.focus({ preventScroll: true });
      }
    },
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
    // A patch puts back the server's class and style: a tooltip Escape
    // closed stays closed, and a box tipBack moved stays in the viewport.
    dom: {
      onBeforeElUpdated: function (from, to) {
        if (!from.classList) return;
        if (from.classList.contains("tt") && from.classList.contains("closed")) to.classList.add("closed");
        if (from.classList.contains("tt-box") && from.style.marginLeft) to.style.marginLeft = from.style.marginLeft;
      }
    },
    params: { _csrf_token: token && token.getAttribute("content") }
  });
  liveSocket.connect();
  window.liveSocket = liveSocket;
})();
