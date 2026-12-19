self.addEventListener("push", function (e) {
  var d = {}; try { d = e.data.json() } catch (x) {}
  e.waitUntil(self.registration.showNotification(d.title || "Hazel", { body: d.body || "", icon: "icons/icon-192.png", badge: "icons/icon-192.png", data: { url: d.url || "/admin.html" } }));
});
self.addEventListener("notificationclick", function (e) {
  e.notification.close();
  e.waitUntil(clients.matchAll({ type: "window", includeUncontrolled: true }).then(function (l) {
    for (var i = 0; i < l.length; i++) if (l[i].url.indexOf("admin") > -1 && "focus" in l[i]) return l[i].focus();
    return clients.openWindow(e.notification.data.url);
  }));
});
