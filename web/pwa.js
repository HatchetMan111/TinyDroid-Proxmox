/* Registriert den Service Worker (nur im Secure Context: HTTPS oder localhost).
 * Im LAN-HTTP (http://<CT-IP>:8080) ist navigator.serviceWorker nicht verfügbar –
 * dann läuft alles ohne SW, die Seite selbst funktioniert normal. */
(function () {
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('/sw.js', { scope: '/' }).catch(function () { /* still */ });
  }
})();
