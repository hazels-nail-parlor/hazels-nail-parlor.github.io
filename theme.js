// Light/dark for the client pages (landing and booking status). Follows the phone setting until the visitor taps the toggle.
(function () {
  var d = document.documentElement, m = "auto", q = matchMedia("(prefers-color-scheme:dark)");
  try { m = localStorage.getItem("hz_ctheme") || "auto"; } catch (e) {}
  var ICON = 'width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"';
  var MOON = '<svg ' + ICON + '><path d="M21 12.8A9 9 0 1111.2 3a7 7 0 009.8 9.8z"/></svg>';
  var SUN = '<svg ' + ICON + '><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
  function dark() { return m === "dark" || (m === "auto" && q.matches); }
  function ap() {
    var dk = dark();
    if (dk) d.setAttribute("data-ctheme", "dark"); else d.removeAttribute("data-ctheme");
    var t = document.querySelector('meta[name="theme-color"]'); if (t) t.content = dk ? "#140e10" : "#faf3ea";
    var b = document.getElementById("themeBtn");
    if (b) { b.innerHTML = dk ? SUN : MOON; b.setAttribute("aria-label", dk ? "Switch to light mode" : "Switch to dark mode"); }
  }
  // Circular wipe from the tapped point (View Transitions API), plain switch where unsupported.
  window.hzWipe = function (fn, ev) {
    var rm = matchMedia("(prefers-reduced-motion:reduce)").matches;
    if (!document.startViewTransition || rm) { fn(); return; }
    var x = ev && ev.clientX != null ? ev.clientX : innerWidth / 2, y = ev && ev.clientY != null ? ev.clientY : innerHeight / 2;
    var r = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));
    d.classList.add("theming");
    var t = document.startViewTransition(fn);
    t.ready.then(function () {
      d.animate({ clipPath: ["circle(0px at " + x + "px " + y + "px)", "circle(" + r + "px at " + x + "px " + y + "px)"] },
        { duration: 600, easing: "cubic-bezier(.4,0,.2,1)", pseudoElement: "::view-transition-new(root)" });
    });
    t.finished.finally(function () { d.classList.remove("theming"); });
  };
  window.hzToggle = function (ev) {
    m = dark() ? "light" : "dark";
    try { localStorage.setItem("hz_ctheme", m); } catch (e) {}
    hzWipe(ap, ev);
  };
  ap();
  document.addEventListener("DOMContentLoaded", ap);
  if (q.addEventListener) q.addEventListener("change", function () { if (m === "auto") ap(); });
})();
