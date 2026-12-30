if ('serviceWorker' in navigator) {
  navigator.serviceWorker.getRegistrations().then(function(registrations) {
    for (var r of registrations) {
      r.unregister();
    }
  });
}
if ('caches' in window) {
  caches.keys().then(function(names) {
    for (var n of names) {
      caches.delete(n);
    }
  });
}
window.addEventListener('flutter-first-frame', function () {
  var loader = document.getElementById('loading');
  if (loader) {
    loader.classList.add('fade-out');
    setTimeout(function () {
      loader.remove();
    }, 400);
  }
});
