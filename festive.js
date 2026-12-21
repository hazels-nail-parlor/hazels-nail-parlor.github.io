// Seasonal looks for the landing page. Dates are MM-DD and repeat every year.
// To add a theme: add an entry here and a matching html[data-fest="key"] block in style.css.
window.FEST = {
  packs: [
    { key: "christmas", name: "Christmas",       from: "12-15", to: "12-27", greet: "Merry Christmas from Hazel ✨ Khrisimasi Yabwino!" },
    { key: "newyear",   name: "New Year",        from: "12-28", to: "01-03", greet: "Happy New Year! Start the year with fresh nails ✨" },
    { key: "valentine", name: "Valentine’s Day", from: "02-07", to: "02-15", greet: "Treat yourself this Valentine’s ♡" }
  ],
  find: function (key) { for (var i = 0; i < this.packs.length; i++) if (this.packs[i].key === key) return this.packs[i]; return null; },
  active: function (set, d) {
    set = set || { mode: "auto" };
    if (set.mode === "off") return null;
    if (set.mode === "force") return this.find(set.pack);
    var p2 = function (n) { return (n < 10 ? "0" : "") + n; }, md = p2(d.getMonth() + 1) + "-" + p2(d.getDate());
    for (var i = 0; i < this.packs.length; i++) {
      var p = this.packs[i], on = p.from <= p.to ? (md >= p.from && md <= p.to) : (md >= p.from || md <= p.to);
      if (on) return p;
    }
    return null;
  }
};
