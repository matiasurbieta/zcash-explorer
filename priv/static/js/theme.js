// Runs in <head> before first paint. localStorage "color-theme" holds "light"
// or "dark" when the visitor picked one; anything else is System. "reduce-motion"
// is Preferences' Reduce motion.
// System sets no class: app.css follows the OS setting itself.
(function (c) {
  var theme = null;
  c.add("js");
  try {
    theme = localStorage.getItem("color-theme");
    if (localStorage.getItem("reduce-motion") === "1") c.add("reduce");
  } catch (e) {}
  if (theme === "light" || theme === "dark") c.add(theme);
})(document.documentElement.classList);
