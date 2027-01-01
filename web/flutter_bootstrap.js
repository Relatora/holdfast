{{flutter_js}}
{{flutter_build_config}}

// Starts the app. Everything comes from where the page came from, letters too:
// left alone, Flutter asks Google for those that the app doesn't bring, which
// would tell Google who opens Holdfast and when.
(() => {
  const wait = document.getElementById('wait');
  const stuck = (words) => {
    if (!wait.isConnected) return;
    wait.classList.add('stuck');
    document.getElementById('says').textContent = words;
  };
  const slow = setTimeout(() => {
    if (wait.isConnected) document.getElementById('says').textContent = 'Still loading. The first time takes longest.';
  }, 12000);

  _flutter.loader
    .load({
      onEntrypointLoaded: async (engine) => {
        const app = await engine.initializeEngine({
          fontFallbackBaseUrl: new URL('fonts/', document.baseURI).href,
        });
        await app.runApp();
        clearTimeout(slow);
        wait.remove();
      },
    })
    .catch((error) => {
      console.error(error);
      stuck('Holdfast could not start here. Reload the page, or try a newer browser.');
    });
  addEventListener('error', (e) => {
    if (e.target?.tagName === 'SCRIPT') stuck('Holdfast did not load. Look at your connection, then reload the page.');
  }, true);
})();
