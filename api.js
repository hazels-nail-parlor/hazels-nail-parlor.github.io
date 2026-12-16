function rpc(fn, args) {
  return fetch(CFG.SB_URL + "/rest/v1/rpc/" + fn, {
    method: "POST",
    headers: { "apikey": CFG.SB_KEY, "Content-Type": "application/json" },
    body: JSON.stringify(args || {})
  }).then(function (r) {
    return r.text().then(function (t) {
      var j = null; try { j = t ? JSON.parse(t) : null } catch (e) {}
      if (!r.ok) { var e = new Error((j && j.message) || "error"); e.code = j && j.code; throw e }
      return j;
    });
  });
}
