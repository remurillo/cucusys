{{flutter_js}}
{{flutter_build_config}}

(function () {
  const showBootError = (msg) => {
    const el = document.getElementById('boot-loader');
    if (!el) return;
    el.innerHTML =
      '<div style="color:#f87171;font-weight:600">No se pudo iniciar CucuSys Web</div>' +
      '<div style="max-width:520px;text-align:center;color:#94a3b8;font-size:13px">' +
      String(msg || 'Error desconocido') +
      '</div>';
  };

  try {
    _flutter.loader.load({
      config: {
        canvasKitBaseUrl: 'canvaskit/',
      },
      onEntrypointLoaded: async function (engineInitializer) {
        try {
          const appRunner = await engineInitializer.initializeEngine({
            canvasKitBaseUrl: 'canvaskit/',
          });
          await appRunner.runApp();
          const loader = document.getElementById('boot-loader');
          if (loader) loader.remove();
        } catch (err) {
          console.error('CucuSys Web init error:', err);
          showBootError(err && err.message ? err.message : err);
        }
      },
    });
  } catch (err) {
    console.error('CucuSys Web bootstrap error:', err);
    showBootError(err && err.message ? err.message : err);
  }
})();
