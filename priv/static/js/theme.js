// Runs in <head> before first paint. localStorage "color-theme" holds "light"
// or "dark" when the visitor picked one; anything else is System.
// System still gets .dark on a dark OS because legacy.css uses Tailwind's
// class-based dark mode; that branch goes with legacy.css (Phase 12).
(function (c) {
  var theme = null;
  c.add("js");
  try {
    theme = localStorage.getItem("color-theme");
  } catch (e) {}
  if (theme === "light" || theme === "dark") c.add(theme);
  else if (matchMedia("(prefers-color-scheme: dark)").matches) c.add("dark");
})(document.documentElement.classList);
